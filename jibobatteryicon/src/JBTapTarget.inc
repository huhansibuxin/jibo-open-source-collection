/* 1.0.20: 长按弹窗整套去掉，只留赞助/公告页需要的「关闭」目标对象。
 * 仍然是 runtime 建类、无 block、无 CFString 字面量。 */
static id JBTapTarget;
static id JBTapTargetObject(void);
static void JBClosePage(id target,SEL command,id sender) {
 (void)target;(void)command;
 id responder=sender;
 while(responder && ![responder isKindOfClass:UIViewController.class]) responder=[responder nextResponder];
 if([responder isKindOfClass:UIViewController.class])
  ((void(*)(id,SEL,BOOL,id))objc_msgSend)(responder,JBSel("dismissViewControllerAnimated:completion:"),YES,nil);
}
static id JBTapTargetObject(void) {
 if(JBTapTarget) return JBTapTarget;
 const char *name="JBBatteryTapTarget014";
 if(objc_getClass(name)) return nil; /* A foreign class collision fails closed. */
 Class cls=objc_allocateClassPair(NSObject.class,name,0);
 if(!cls) return nil;
 if(!class_addMethod(cls,JBSel("jb014ClosePage:"),(IMP)JBClosePage,"v@:@")) {
  objc_disposeClassPair(cls);return nil;
 }
 objc_registerClassPair(cls);JBTapTarget=[cls new];
 JBLog("target class registered %s",name);
 return JBTapTarget;
}
