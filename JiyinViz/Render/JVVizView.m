// JVVizView.m — 频谱渲染视图（CAEAGLLayer + GLES2，透明背景）
// 作者：季伯腾
#import "JVVizView.h"
#import "JVShaders.h"
#import <QuartzCore/QuartzCore.h>
#import <OpenGLES/ES2/gl.h>
#import <OpenGLES/ES2/glext.h>
#include <string.h>
#include <math.h>
#include <stddef.h>
#include "../src/JVModel.h"
#include "../src/JVVertex.h"
#include "../Audio/JVAudio.h"

/* 三份顶点缓冲放在静态区：避免每帧 malloc */
static JVVert gBlockBuf[JV_MAX_BLOCK_VERTS];
static JVVert gThreadBuf[JV_MAX_THREAD_VERTS];
static JVVert gPartBuf[JV_MAX_PART_VERTS];
static JVDraw gDraw;

@interface JVEAGLLayer : CAEAGLLayer
@end

@implementation JVEAGLLayer
- (instancetype)init {
    if ((self = [super init])) {
        /* 关键：不透明=NO 才能和下面的内容混合出「浮在屏幕上」的观感 */
        self.opaque = NO;
        self.drawableProperties = @{
            kEAGLDrawablePropertyRetainedBacking: @NO,
            kEAGLDrawablePropertyColorFormat: kEAGLColorFormatRGBA8,
        };
        self.contentsScale = [UIScreen mainScreen].scale;
    }
    return self;
}
@end

@implementation JVVizView {
    EAGLContext *_ctx;
    GLuint _colorRB;
    GLuint _prog;
    GLuint _vboBlocks, _vboThreads, _vboParts;
    GLint _aPos, _aLocal, _aHalf, _aRad, _aColor, _aShade, _aMode;
    GLint _uViewSize, _uPixelRatio;

    CADisplayLink *_link;
    CFTimeInterval _lastTick;
    JVModel _model;
    JVBuildCfg _cfg;
    BOOL _glReady;
    BOOL _started;
    BOOL _inBackground;
    int  _frameSkip;

    CGPoint _panStartCenter;
    UIPanGestureRecognizer *_pan;
    UITapGestureRecognizer *_tap;
    UIPinchGestureRecognizer *_pinch;
    CGFloat _pinchStartFrac;
}

+ (Class)layerClass {
    return [JVEAGLLayer class];
}

#pragma mark - 生命周期

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) [self commonInit];
    return self;
}

- (instancetype)initWithCoder:(NSCoder *)coder {
    if ((self = [super initWithCoder:coder])) [self commonInit];
    return self;
}

- (void)commonInit {
    self.backgroundColor = [UIColor clearColor];
    self.opaque = NO;
    self.userInteractionEnabled = YES;
    self.multipleTouchEnabled = NO;
    self.clipsToBounds = NO;

    _palette = 0;
    _sensitivity = 1.0;
    _widthFraction = 0.94;
    _locked = NO;
    _normCenter = CGPointMake(0.5, 0.40);

    JVModelInit(&_model, JV_PALETTE_CYAN, 1.0f);
    _cfg = JVBuildDefaultCfg();
    JVDrawInit(&gDraw, gBlockBuf, JV_MAX_BLOCK_VERTS,
               gThreadBuf, JV_MAX_THREAD_VERTS,
               gPartBuf, JV_MAX_PART_VERTS);

    _tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap:)];
    [self addGestureRecognizer:_tap];

    _pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    _pan.maximumNumberOfTouches = 1;
    [self addGestureRecognizer:_pan];

    /* 双指捏合调大小（锁定时禁用，和拖动一起） */
    _pinch = [[UIPinchGestureRecognizer alloc] initWithTarget:self action:@selector(handlePinch:)];
    [self addGestureRecognizer:_pinch];

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserver:self selector:@selector(appDidEnterBackground:)
               name:UIApplicationDidEnterBackgroundNotification object:nil];
    [nc addObserver:self selector:@selector(appDidBecomeActive:)
               name:UIApplicationDidBecomeActiveNotification object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
    [self stop];
    [self teardownGL];
}

- (void)appDidEnterBackground:(NSNotification *)n { _inBackground = YES; [self stop]; }
- (void)appDidBecomeActive:(NSNotification *)n {
    _inBackground = NO;
    if (_started) [self start];
}

#pragma mark - 属性

- (void)setPalette:(NSInteger)palette {
    _palette = palette;
    JVModelSetStyle(&_model, (int)palette);
}

- (void)setSensitivity:(CGFloat)sensitivity {
    _sensitivity = sensitivity;
    JVModelSetSensitivity(&_model, (float)sensitivity);
}

- (void)setLocked:(BOOL)locked {
    _locked = locked;
    _pan.enabled = !locked;
    _pinch.enabled = !locked;
}

- (void)setWidthFraction:(CGFloat)widthFraction {
    _widthFraction = widthFraction;
    [self applyNormCenter:_normCenter inBounds:(self.superview ? self.superview.bounds.size
                                                              : [UIScreen mainScreen].bounds.size)];
}

- (void)setNormCenter:(CGPoint)nc {
    _normCenter = nc;
    [self applyNormCenter:nc inBounds:(self.superview ? self.superview.bounds.size
                                                     : [UIScreen mainScreen].bounds.size)];
}

- (void)applyNormCenter:(CGPoint)nc inBounds:(CGSize)screen {
    if (screen.width < 2 || screen.height < 2) return;
    nc.x = MAX(0.f, MIN(1.f, nc.x));
    nc.y = MAX(0.f, MIN(1.f, nc.y));

    JVRect r = JVLayoutCompute((float)_widthFraction, 4.0f,
                               (float)(nc.x * screen.width), (float)(nc.y * screen.height),
                               (float)screen.width, (float)screen.height);

    CGRect f = CGRectMake(roundf(r.x), roundf(r.y), roundf(r.w), roundf(r.h));
    if (!CGRectEqualToRect(self.frame, f)) {
        self.frame = f;
        [self setNeedsLayout];
        [self layoutIfNeeded];
    }
    _normCenter = CGPointMake((r.x + r.w * 0.5f) / screen.width,
                              (r.y + r.h * 0.5f) / screen.height);
}

#pragma mark - 手势

- (void)handleTap:(UITapGestureRecognizer *)g {
    if (g.state != UIGestureRecognizerStateEnded) return;
    if ([self.delegate respondsToSelector:@selector(vizViewDidTap:)]) {
        [self.delegate vizViewDidTap:self];
    }
}

- (void)handlePan:(UIPanGestureRecognizer *)g {
    if (_locked) return;
    UIView *host = self.superview;
    if (!host) return;
    CGSize s = host.bounds.size;

    if (g.state == UIGestureRecognizerStateBegan) {
        _panStartCenter = CGPointMake(CGRectGetMidX(self.frame), CGRectGetMidY(self.frame));
        return;
    }
    if (g.state == UIGestureRecognizerStateChanged) {
        CGPoint t = [g translationInView:host];
        CGPoint c = CGPointMake(_panStartCenter.x + t.x, _panStartCenter.y + t.y);
        JVRect r = JVLayoutCompute((float)_widthFraction, 4.0f,
                                   (float)c.x, (float)c.y,
                                   (float)s.width, (float)s.height);
        self.frame = CGRectMake(r.x, r.y, r.w, r.h);
        return;
    }
    if (g.state == UIGestureRecognizerStateEnded ||
        g.state == UIGestureRecognizerStateCancelled) {
        CGPoint mid = CGPointMake(CGRectGetMidX(self.frame), CGRectGetMidY(self.frame));
        _normCenter = CGPointMake(mid.x / MAX(1.f, s.width), mid.y / MAX(1.f, s.height));
        if ([self.delegate respondsToSelector:@selector(vizView:didMoveToCenter:)]) {
            [self.delegate vizView:self didMoveToCenter:_normCenter];
        }
    }
}

- (void)handlePinch:(UIPinchGestureRecognizer *)g {
    if (_locked) return;
    if (g.state == UIGestureRecognizerStateBegan) {
        _pinchStartFrac = _widthFraction;
        return;
    }
    if (g.state != UIGestureRecognizerStateChanged &&
        g.state != UIGestureRecognizerStateEnded) return;

    CGFloat f = _pinchStartFrac * g.scale;
    f = MAX(0.20f, MIN(1.0f, f));

    /* 直接改宽度，不触发重新布局循环 */
    _widthFraction = f;
    UIView *host = self.superview;
    if (host) {
        CGSize s = host.bounds.size;
        CGPoint mid = CGPointMake(CGRectGetMidX(self.frame), CGRectGetMidY(self.frame));
        JVRect r = JVLayoutCompute((float)f, 4.0f, (float)mid.x, (float)mid.y,
                                   (float)s.width, (float)s.height);
        self.frame = CGRectMake(r.x, r.y, r.w, r.h);
    }

    if (g.state == UIGestureRecognizerStateEnded) {
        if ([self.delegate respondsToSelector:@selector(vizView:didChangeWidthFraction:)]) {
            [self.delegate vizView:self didChangeWidthFraction:f];
        }
    }
}

#pragma mark - GL 初始化

static GLuint jvCompile(GLenum type, const char *src, const char *tag) {
    GLuint s = glCreateShader(type);
    if (!s) return 0;
    glShaderSource(s, 1, &src, NULL);
    glCompileShader(s);
    GLint ok = 0;
    glGetShaderiv(s, GL_COMPILE_STATUS, &ok);
    if (!ok) {
        char log[1024] = {0};
        glGetShaderInfoLog(s, sizeof(log) - 1, NULL, log);
        NSLog(@"[Jiyin] shader %s compile failed: %s", tag, log);
        glDeleteShader(s);
        return 0;
    }
    return s;
}

- (BOOL)setupGL {
    _ctx = [[EAGLContext alloc] initWithAPI:kEAGLRenderingAPIOpenGLES2];
    if (!_ctx) {
        NSLog(@"[Jiyin] EAGLContext 创建失败（设备不支持 GLES2）");
        return NO;
    }
    if (![EAGLContext setCurrentContext:_ctx]) {
        NSLog(@"[Jiyin] 无法激活 GL 上下文");
        return NO;
    }

    CAEAGLLayer *layer = (CAEAGLLayer *)self.layer;
    layer.contentsScale = self.contentScaleFactor;

    glGenRenderbuffers(1, &_colorRB);
    glBindRenderbuffer(GL_RENDERBUFFER, _colorRB);
    if (![_ctx renderbufferStorage:GL_RENDERBUFFER fromDrawable:layer]) {
        NSLog(@"[Jiyin] renderbufferStorage 失败");
        return NO;
    }

    GLuint vs = jvCompile(GL_VERTEX_SHADER, kJVVizVertSrc, "vert");
    GLuint fs = jvCompile(GL_FRAGMENT_SHADER, kJVVizFragSrc, "frag");
    if (!vs || !fs) return NO;

    _prog = glCreateProgram();
    glAttachShader(_prog, vs);
    glAttachShader(_prog, fs);
    glLinkProgram(_prog);
    GLint linked = 0;
    glGetProgramiv(_prog, GL_LINK_STATUS, &linked);
    glDeleteShader(vs);
    glDeleteShader(fs);
    if (!linked) {
        char log[1024] = {0};
        glGetProgramInfoLog(_prog, sizeof(log) - 1, NULL, log);
        NSLog(@"[Jiyin] program link failed: %s", log);
        return NO;
    }

    _aPos    = glGetAttribLocation(_prog, "aPos");
    _aLocal  = glGetAttribLocation(_prog, "aLocal");
    _aHalf   = glGetAttribLocation(_prog, "aHalf");
    _aRad    = glGetAttribLocation(_prog, "aRad");
    _aColor  = glGetAttribLocation(_prog, "aColor");
    _aShade  = glGetAttribLocation(_prog, "aShade");
    _aMode   = glGetAttribLocation(_prog, "aMode");
    _uViewSize   = glGetUniformLocation(_prog, "uViewSize");
    _uPixelRatio = glGetUniformLocation(_prog, "uPixelRatio");

    /* 缺任何一个必需属性都视为失败，不带着半残管线跑 */
    if (_aPos < 0 || _aLocal < 0 || _aHalf < 0 || _aRad < 0 ||
        _aColor < 0 || _aShade < 0 || _aMode < 0 ||
        _uViewSize < 0 || _uPixelRatio < 0) {
        NSLog(@"[Jiyin] 着色器接口不匹配 pos=%d local=%d half=%d rad=%d color=%d shade=%d mode=%d",
              _aPos, _aLocal, _aHalf, _aRad, _aColor, _aShade, _aMode);
        return NO;
    }

    glGenBuffers(1, &_vboBlocks);
    glGenBuffers(1, &_vboThreads);
    glGenBuffers(1, &_vboParts);

    glDisable(GL_DEPTH_TEST);
    glDisable(GL_CULL_FACE);
    glEnable(GL_BLEND);
    glBlendFunc(GL_SRC_ALPHA, GL_ONE_MINUS_SRC_ALPHA);
    glClearColor(0.f, 0.f, 0.f, 0.f);

    _glReady = YES;
    return YES;
}

- (void)teardownGL {
    if (!_ctx) return;
    if ([EAGLContext setCurrentContext:_ctx]) {
        if (_vboBlocks) glDeleteBuffers(1, &_vboBlocks);
        if (_vboThreads) glDeleteBuffers(1, &_vboThreads);
        if (_vboParts) glDeleteBuffers(1, &_vboParts);
        if (_prog) glDeleteProgram(_prog);
        if (_colorRB) glDeleteRenderbuffers(1, &_colorRB);
    }
    _vboBlocks = _vboThreads = _vboParts = 0;
    _prog = 0; _colorRB = 0; _glReady = NO;
    [EAGLContext setCurrentContext:nil];
    _ctx = nil;
}

#pragma mark - 渲染循环

- (void)start {
    _started = YES;
    if (_inBackground) return;
    if (!_glReady && ![self setupGL]) {
        _started = NO;
        return;
    }
    if (!_link) {
        _link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
        /* 30fps：频谱刷新没那么敏感，省电也不影响观感 */
        if ([_link respondsToSelector:@selector(setPreferredFramesPerSecond:)]) {
            _link.preferredFramesPerSecond = 30;
        } else {
            _link.frameInterval = 2;
        }
        [_link addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
    _lastTick = CACurrentMediaTime();
}

- (void)stop {
    if (_link) {
        [_link invalidate];
        _link = nil;
    }
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window) {
        if (_started) [self start];
    } else {
        [self stop];
    }
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (_glReady && _ctx) {
        if ([EAGLContext setCurrentContext:_ctx]) {
            CAEAGLLayer *layer = (CAEAGLLayer *)self.layer;
            layer.contentsScale = self.contentScaleFactor;
            glBindRenderbuffer(GL_RENDERBUFFER, _colorRB);
            [_ctx renderbufferStorage:GL_RENDERBUFFER fromDrawable:layer];
        }
    }
}

- (void)tick:(CADisplayLink *)link {
    if (_inBackground) return;

    CFTimeInterval now = CACurrentMediaTime();
    float dt = (float)(now - _lastTick);
    _lastTick = now;
    if (dt <= 0.f || dt > 0.5f) dt = 1.f / 30.f;

    /* FFT 每两帧一次即可，节省 CPU */
    if (++_frameSkip % 2 == 0) [[JVAudio shared] computeSpectrum];

    float bands[JV_AUDIO_BANDS];
    [[JVAudio shared] copyBands:bands count:JV_AUDIO_BANDS];
    JVModelFeedBands(&_model, bands, JV_AUDIO_BANDS);
    JVModelTick(&_model, dt);

    [self renderOneFrame];
}

- (void)renderOneFrame {
    if (!_glReady || !_ctx) return;
    if (![EAGLContext setCurrentContext:_ctx]) return;

    CGSize sz = self.bounds.size;
    if (sz.width < 2.f || sz.height < 2.f) return;

    JVBuildFrame(&_model, (float)sz.width, (float)sz.height, &_cfg, &gDraw);

    glBindRenderbuffer(GL_RENDERBUFFER, _colorRB);
    glClear(GL_COLOR_BUFFER_BIT);
    glUseProgram(_prog);
    glUniform2f(_uViewSize, (float)sz.width, (float)sz.height);
    glUniform1f(_uPixelRatio, (float)self.contentScaleFactor);

    [self draw:gDraw.blocks count:gDraw.blockCount vbo:_vboBlocks];
    [self draw:gDraw.threads count:gDraw.threadCount vbo:_vboThreads];
    [self draw:gDraw.particles count:gDraw.particleCount vbo:_vboParts];

    [_ctx presentRenderbuffer:GL_RENDERBUFFER];
}

- (void)draw:(JVVert *)verts count:(int)count vbo:(GLuint)vbo {
    if (count <= 0 || !verts || !vbo) return;

    glBindBuffer(GL_ARRAY_BUFFER, vbo);
    glBufferData(GL_ARRAY_BUFFER, (GLsizeiptr)((size_t)count * sizeof(JVVert)), verts, GL_STREAM_DRAW);

    const GLsizei stride = (GLsizei)sizeof(JVVert);

    #define JV_ATTRIB(idx, n, field) \
        do { if ((idx) >= 0) { \
            glEnableVertexAttribArray(idx); \
            glVertexAttribPointer((idx), (n), GL_FLOAT, GL_FALSE, stride, \
                                  (const GLvoid *)offsetof(JVVert, field)); \
        } } while (0)

    JV_ATTRIB(_aPos,   2, x);
    JV_ATTRIB(_aLocal, 2, lx);
    JV_ATTRIB(_aHalf,  2, sx);
    JV_ATTRIB(_aRad,   1, rad);
    JV_ATTRIB(_aColor, 3, r);
    JV_ATTRIB(_aShade, 1, shade);
    JV_ATTRIB(_aMode,  1, mode);
    #undef JV_ATTRIB

    glDrawArrays(GL_TRIANGLES, 0, count);
}

@end