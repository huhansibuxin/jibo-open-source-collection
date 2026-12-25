#!/usr/bin/env python3
"""Static source/privacy contract; NOT a Sileo runtime/UI test."""
from pathlib import Path
import plistlib,json
p=Path(__file__).resolve().parents[1]
t=(p/'Sources/Tweak.m').read_text(); e=(p/'Engine/JBSTranslator.m').read_text(); r=(p/'Sources/JBSReader.m').read_text(); m=(p/'Makefile').read_text()
checks=0
def check(x):
 global checks
 assert x
 checks+=1
f=plistlib.loads((p/'JiboSileoTranslate.plist').read_bytes())
check(f=={'Filter':{'Bundles':['org.coolstar.SileoStore']}})
for s in ['JBSOSAllowed','JBSOriginalLayout(object,selector)','class_addMethod(cls,selector','class_replaceMethod(cls,selector','insertArrangedSubview:button atIndex:index','CSTextRenderView','text=view.accessibilityLabel','if (!budget)','10000','允许联网翻译','MyMemory','长按','DepictionWebView','JBSParseBingPage','JBSParseBingResponse','failedProviders']:
 check(s in t or s in e)
for forbidden in ['method_exchangeImplementations','object_setIvar','identifierForVendor','Keychain','WKWebView','UIWebView','setPackage:','system(','dlopen(']:
 check(forbidden not in t+e+r)
for s in ['ephemeralSessionConfiguration','HTTPShouldSetCookies=NO','config.URLCache=nil','generation!=s.generation','NSURLErrorCancelled','https://api.mymemory.translated.net/get','sessionConfiguration','900','NSUTF8StringEncoding','responseData','quotaFinished','cn.bing.com']:
 check(s in e)
check('dataDetectorTypes=UIDataDetectorTypeNone' in r)
check('viewDidDisappear' in r and '[self.translator cancel]' in r)
check('ARCHS = arm64 arm64e' in m)
check('TARGET = iphone:clang:latest:15.0' in m)
check('JiboSileoTranslate_LIBRARIES += roothide' in m)
check('季伯 sileo 翻译' in (p/'control').read_text())
print(json.dumps({'static_contract_checks':checks,'runtime_test':False,'success':True},ensure_ascii=False))
