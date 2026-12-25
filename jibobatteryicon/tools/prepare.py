#!/usr/bin/env python3
"""PreferenceLoader inline page: no executable or custom controller class."""
import pathlib,plistlib
P=pathlib.Path(__file__).resolve().parents[1]
def save(name,value):
 d=P/name;d.parent.mkdir(parents=True,exist_ok=True);d.write_bytes(plistlib.dumps(value,sort_keys=False))
save('JiboBatteryIcon.plist',{'Filter':{'Bundles':['com.apple.springboard']}})
items=[
 {'cell':'PSGroupCell','label':'季伯电池图标 · 0.1.4','footerText':'左侧双圆头、绿色电量。描边跟随原生状态栏前景色：浅色底黑边，深色底白边；同一范围内比 test3 放大约 4%–8%。'},
 {'cell':'PSSwitchCell','label':'启用图标','key':'Enabled','defaults':'local.jibo.batteryicon','default':True,'PostNotification':'local.jibo.batteryicon/changed'},
 {'cell':'PSGroupCell','label':'显示方式','footerText':'只替换状态栏电池，不改信号或真实电量。充电动画在显示 100% 时自动停止；未充满且仍在充电时播放。描边随浅深色适配。点击电池，在居中图案空白处显示当前真实电量，3 秒后收起，也可点弹窗关闭。作者：季伯腾。'},
 {'cell':'PSGroupCell','label':'赞助一下（喝杯饮料）','footerText':'感谢支持季伯电池图标的持续维护。点击下方查看微信赞助二维码；也可通过 QQ 交流群反馈问题。'},
 {'cell':'PSButtonCell','label':'查看微信赞助码','action':'jbBattery014Sponsor:'},
 {'cell':'PSButtonCell','label':'加入 QQ交流群 · 934601686','action':'jbBattery014QQ:'}]
entry={'cell':'PSLinkCell','label':'季伯电池图标','icon':'JiboBatteryIcon.png','items':items}
# Traditional libprefs resolves the filename; newer loaders use entry.items.
save('layout/Library/PreferenceLoader/Preferences/JiboBatteryIcon.plist',{'title':'季伯电池图标','entry':entry,'items':items})
print('Wrote SpringBoard filter and resource-only PreferenceLoader page.')
