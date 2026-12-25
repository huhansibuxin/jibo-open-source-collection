# Source-grounded design notes

Upstream inspected: Sileo/Sileo `main`, tree/commit snapshot reported by API as `c9f70158a037dc76b91c450e72af2de0514dd3ee`. Relevant public source URLs:
- `Sileo/UI/PackageViewController/PackageViewController.swift`: `PackageViewController`, UIKit overrides `viewDidLayoutSubviews`, `downloadButton: PackageQueueButton`, `packageInfoView: UIStackView`. UIKit override is ObjC dispatchable; ordinary Swift stored properties are NOT assumed ObjC-visible.
- `Sileo/UI/PackageViewController/PackageViewController.xib`: header horizontal UIStackView contains icon, text stack, PackageQueueButton. Insert one arrangedSubview immediately before the existing button; do not replace or retarget it.
- `Sileo/UI/PackageViewController/DepictionView/DepictionTabView/DepictionTabView.swift`: only the active native tab content is attached to the view hierarchy. Collecting current subviews gives current tab, not detached inactive changelog text.
- `Sileo/UI/PackageViewController/DepictionView/DepictionMarkdownView/DepictionMarkdownViewFast.swift` and `DepictionMarkdownViewSlow.swift`: body text is CSTextView; reflow height comes from a separate private Swift attributedString. Directly replacing textView alone would desynchronize height, so this beta uses a separate reader instead.
- `Sileo/Contrib/CSTextView.swift`: Swift `attributedText` not annotated @objc; `respondsToSelector` may fail. Never use unguarded KVC or ivar offsets to access it.
- `Sileo/Contrib/CSTextRenderView.swift`: `attributedText.didSet` assigns `accessibilityLabel = attributedText?.string` and staticText traits. The reader can collect this UIKit string under allowed native depiction containers without interpreting Swift ABI. The optional ObjC attributedText getter is only used if it really exists with an object return signature.

Local static corroboration only: Sileo 2.5.1-15, Bundle ID org.coolstar.SileoStore, MinOS15.0 on iOS16.5. Runtime class strings include Sileo.PackageViewController, PackageQueueButton, CSTextView and CSTextRenderView. Bundle/Info.plist and binary were only read; no install, runtime injection or actual selector/UI test. The local copies are NOT in this repository or source artifact. This does not establish compatibility with all Sileo forks/releases.

Network measurements (2026-12-20, mainland-China egress, one phrase “Legacy folder panel, but with a modern UI!”):
- MyMemory `GET /get`: HTTP 429 with `MYMEMORY WARNING: YOU USED ALL AVAILABLE FREE TRANSLATIONS FOR TODAY…` in `responseData.translatedText` while `quotaFinished` is null — quota is per egress IP, so beta7 additionally refuses to display that warning as a translation.
- Google `translate.googleapis.com/translate_a/single`: HTTP 503 `upstream connect error … connection timeout`.
- LibreTranslate public instances: `translate.astian.org` no TCP connection; `de.libretranslate.com` Cloudflare HTTP 403.
- `edge.microsoft.com/translate/auth`: HTTP 404; `api-edge.cognitive.microsofttranslator.com` without a token: 401.
- Lingva mirrors (`lingva.ml`, `lingva.thedaviddelta.com`, `translate.plausibility.cloud`): 403 / 503 DEPLOYMENT_PAUSED / 502.
- Baidu web endpoints: `fanyi.baidu.com/transapi` answers HTTP 200 with an empty body (WAF), `fanyi.youdao.com/translate_o` answers `{"errorCode":50}` (signature scheme changed). Both were rejected in favour of the documented, key-based Baidu Translate open API (`fanyi-api.baidu.com/api/trans/vip/translate`, sign = MD5(appid + q + salt + key)).

Consequence: no key-free public translation endpoint was reachable and usable from a mainland network, so beta4 moved to user-supplied credentials (Baidu open API, or any OpenAI-compatible `/chat/completions` endpoint such as DeepSeek) with MyMemory kept only as a quota-limited fallback. These are one-phrase reachability checks, not device/plugin end-to-end tests.

Addendum (beta7): `cn.bing.com` is reachable from the same egress. `GET /translator` returns a page whose `IG:"…"` value and `params_AbusePreventionHelper = [<key>,"<token>",3600000]` pair authorise `POST /ttranslatev3?isVertical=1&IG=<IG>&IID=translator.5029.1` (form: fromLang=auto-detect, to=zh-Hans, text, token, key). Requests need a browser User-Agent and the IG query parameter; cookies are not required. Missing IG or token yields `{"statusCode":205}` / `400`, so beta7 refetches the token once and then gives up.


## beta7 (free-only)

The keyed providers were removed entirely: no Baidu, no OpenAI-compatible endpoint,
no credential storage, no credential UI. Only two key-less channels remain:
Bing (`cn.bing.com/translator` page token + `ttranslatev3`) and MyMemory. Both were
reachability-tested from a mainland egress; MyMemory is quota-limited per IP, so it
stays last. The settings bundle now ships three switches and zero editors, and
`Tests/test_beta7.py` fails the build if any keyed provider text reappears.
