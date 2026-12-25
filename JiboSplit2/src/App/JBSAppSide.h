#ifndef JBS_APP_SIDE_H
#define JBS_APP_SIDE_H

#import <UIKit/UIKit.h>
#import "JBSCommon.h"

/* 在目标 App 进程内启动：命中会话就把自己的窗口夹到指定矩形 */
void JBSStartAppSide(void);

#endif