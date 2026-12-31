#define CR_WRITER 1
#import "Policy.h"
#import <UIKit/UIKit.h>
#import "Options.h"

@protocol CRPPage <NSObject>
- (NSString *)applicationIdentifier;
- (NSString *)containerIdentifier;
- (void)reloadSpecifier:(id)s animated:(BOOL)a;
@end
@protocol CRPS <NSObject>
+ (id)preferenceSpecifierNamed:(NSString *)name target:(id)target set:(SEL)set get:(SEL)get detail:(Class)detail cell:(NSInteger)cell edit:(Class)edit;
+ (id)groupSpecifierWithName:(NSString *)name;
- (void)setProperty:(id)val forKey:(NSString *)key;
- (id)propertyForKey:(NSString *)key;
- (void)setButtonAction:(SEL)action;
- (void)setName:(NSString *)name;
@end
static char crAnchor;
static NSString *crTitle(CRState state,NSString *token){
 if(state==CRPaired)return [@"Loon 线路标识：" stringByAppendingString:token];
 return state==CRUnknown?@"Loon 线路标识：不可读":@"Loon 线路标识：未绑定";
}
@interface CRRuleRows : NSObject
@property(nonatomic,weak) UIViewController<CRPPage> *vc;
@property(nonatomic,weak) NSArray *list;
@property(nonatomic,weak) id<CRPS> nativeName, row, group;
@property(nonatomic,copy) NSString *app, *cid, *token;
@property(nonatomic) CRState state;
- (BOOL)live;
- (void)edit;
@end
@implementation CRRuleRows
- (BOOL)live{
 UIViewController<CRPPage> *v=self.vc;NSArray *a=self.list;id n=self.nativeName,r=self.row;
 return v&&n&&r&&a&&[a indexOfObjectIdenticalTo:n]!=NSNotFound&&[a indexOfObjectIdenticalTo:r]!=NSNotFound&&objc_getAssociatedObject(v,&crAnchor)==self&&[self.app isEqual:[v applicationIdentifier]]&&[self.cid isEqual:crCID([v containerIdentifier])];
}
- (void)notice:(NSString *)message{
 UIViewController *v=self.vc;if(![self live]||!v.viewIfLoaded.window||v.presentedViewController)return;
 UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Loon 线路标识" message:message preferredStyle:UIAlertControllerStyleAlert];
 [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
 [v presentViewController:a animated:YES completion:nil];
}
- (void)edit{
 UIViewController<CRPPage> *v=self.vc;
 if(![self live]||!v.viewIfLoaded.window||v.presentedViewController||v.navigationController.topViewController!=v)return;
 if(self.state==CRUnknown){[self notice:@"标识文件无法读取，未覆盖。请重新打开容器详情。"];return;}
 UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Loon 线路标识" message:@"分级选择：类型 → 代号/配置档 → 地区。选项随 CR-Bridge.js 更新。保存后，从桌面菜单启动该容器时会先切换 Loon 线路，切换失败不启动。" preferredStyle:UIAlertControllerStyleAlert];
 NSString *initial=self.token;
 __block CRRoutePicker *picker=nil;
 [a addTextFieldWithConfigurationHandler:^(UITextField *f){f.placeholder=@"代理策略（点选）";picker=crAttachRoutePicker(f,initial);}];
 objc_setAssociatedObject(a,@selector(edit),picker,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
 __weak typeof(self) weakSelf=self;
 [a addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x){
  CRRuleRows *r=weakSelf;
  if(![r live])return;
  NSString *token=crLabelFromText(picker.field.text);
  if(token&&!crToken(token)){
   dispatch_async(dispatch_get_main_queue(),^{[weakSelf notice:@"选项无效，未保存。"];});return;
  }
  if(!crWrite(r.app,r.cid,initial,token)){
   dispatch_async(dispatch_get_main_queue(),^{[weakSelf notice:@"未保存。请退出页面后重试。"];});return;
  }
  r.token=token;r.state=token?CRPaired:CRUnset;
  [r.row setName:crTitle(r.state,token)];
  dispatch_async(dispatch_get_main_queue(),^{CRRuleRows *row=weakSelf;if([row live]&&row.vc.viewIfLoaded.window)[row.vc reloadSpecifier:row.row animated:NO];});
 }]];
 [v presentViewController:a animated:YES completion:nil];
}
@end
// 0.6.0: type-only signature checks (crSig), no frame offsets, so the
// checks survive iOS/arch encoding differences. PSSpecifier is a public
// Preferences framework class; its shape is not Crane-version specific.
static BOOL crCheckSpec(Class c){
 return c&&crSig(class_getClassMethod(c,@selector(preferenceSpecifierNamed:target:set:get:detail:cell:edit:)),"@","@@::#q#")&&
 crSig(class_getClassMethod(c,@selector(groupSpecifierWithName:)),"@","@")&&crSig(class_getInstanceMethod(c,@selector(setProperty:forKey:)),"v","@@")&&crSig(class_getInstanceMethod(c,@selector(propertyForKey:)),"@","@")&&crSig(class_getInstanceMethod(c,@selector(setButtonAction:)),"v",":")&&crSig(class_getInstanceMethod(c,@selector(setName:)),"v","@");
}
static BOOL crAppend(UIViewController<CRPPage> *v,NSMutableArray *list){
 if(!NSThread.isMainThread||![list isKindOfClass:NSMutableArray.class]||list.count>256)return NO;
 CRRuleRows *old=objc_getAssociatedObject(v,&crAnchor);
 if(old.list==list&&[old live])return NO;
 if(old&&old.list==list){id row=old.row,group=old.group;if(row)[list removeObjectIdenticalTo:row];if(group)[list removeObjectIdenticalTo:group];}
 if(old)objc_setAssociatedObject(v,&crAnchor,nil,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 if(!list.count)return NO;
 Class<CRPS> c=(Class<CRPS>)NSClassFromString(@"PSSpecifier");if(!crCheckSpec(c))return NO;
 id<CRPS> native=nil;
 for(id<CRPS> s in list){if(![s isKindOfClass:c])continue;
  if([s propertyForKey:@"CRRuleMarker"])return NO;
  if([[s propertyForKey:@"key"] isEqual:@"name"])native=s;
 }
 // This row is created after Crane's own page gate. No authentication state is inspected.
 if(!native)return NO;
 NSString *app=[v applicationIdentifier],*cid=crCID([v containerIdentifier]);if(!crApp(app)||!cid)return NO;
 CRRuleRows *r=[CRRuleRows new];r.vc=v;r.list=list;r.nativeName=native;r.app=app;r.cid=cid;
 NSString *token=nil;r.state=crLookup(app,cid,&token);r.token=token;
 id<CRPS> group=[c groupSpecifierWithName:@"容器分流"],row=[c preferenceSpecifierNamed:crTitle(r.state,token) target:r set:NULL get:NULL detail:Nil cell:13 edit:Nil];
 if(!group||!row)return NO;
 [group setProperty:@YES forKey:@"CRRuleMarker"];
 [group setProperty:@"桌面菜单启动容器前自动切换到该线路并等回执确认，失败不启动。" forKey:@"footerText"];
 [row setButtonAction:@selector(edit)];r.row=row;r.group=group;
 objc_setAssociatedObject(v,&crAnchor,r,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 [list addObjectsFromArray:@[group,row]];return YES;
}

typedef id (*CRList)(id,SEL);
static CRList crOrig;
static id crSpecs(id self,SEL s){
 id result=crOrig(self,s);
 @try{crAppend(self,result);}@catch(NSException *e){}
 return result;
}
static BOOL crBind(Class c){
 if(!c||crOrig||!NSThread.isMainThread)return NO;
 Method own=class_getInstanceMethod(c,@selector(specifiers));
 if(!crSig(own,"@",NULL)||own==class_getInstanceMethod(class_getSuperclass(c),@selector(specifiers)))return NO;
 if(!crSig(class_getInstanceMethod(c,@selector(applicationIdentifier)),"@",NULL)||!crSig(class_getInstanceMethod(c,@selector(containerIdentifier)),"@",NULL)||!crSig(class_getInstanceMethod(c,@selector(reloadSpecifier:animated:)),"v","@B"))return NO;
 IMP imp=method_getImplementation(own);if(!imp||imp==(IMP)crSpecs)return NO;
 crOrig=(CRList)imp;method_setImplementation(own,(IMP)crSpecs);return YES;
}
#ifndef CR_LAB
// 0.6.0: no CranePrefs UUID gate. Primary: the known controller class name
// in the CranePrefs bundle image, validated by method signatures in
// crBind. Fallback (class renamed in a future Crane): scan classes whose
// image is the CranePrefs bundle for a UIViewController subclass with its
// own -specifiers plus applicationIdentifier/containerIdentifier/
// reloadSpecifier:animated:; bind only when exactly one candidate exists,
// otherwise degrade (no settings row) rather than guess.
static BOOL crPrefsImageLoaded(void){
 for(uint32_t i=0;i<_dyld_image_count();i++){
  const char *n=_dyld_get_image_name(i);
  if(n&&strstr(n,"/CranePrefs.bundle/"))return YES;
 }
 return NO;
}
static void crTry(BOOL allowScan){
 if(crOrig||!NSThread.isMainThread)return;
 Class c=objc_lookUpClass("CRPContainerConfigurationListController");
 const char *p=c?class_getImageName(c):NULL;
 if(c&&p&&strstr(p,"/CranePrefs.bundle/")){crBind(c);return;}
 if(!allowScan||!crPrefsImageLoaded())return;
 unsigned int count=0;Class *list=objc_copyClassList(&count);
 if(!list)return;
 Class found=NULL;NSUInteger candidates=0;
 for(unsigned int i=0;i<count;i++){
  Class cls=list[i];
  const char *img=class_getImageName(cls);
  if(!img||!strstr(img,"/CranePrefs.bundle/"))continue;
  if(![cls isSubclassOfClass:UIViewController.class])continue;
  Method own=class_getInstanceMethod(cls,@selector(specifiers));
  if(!crSig(own,"@",NULL)||own==class_getInstanceMethod(class_getSuperclass(cls),@selector(specifiers)))continue;
  if(!crSig(class_getInstanceMethod(cls,@selector(applicationIdentifier)),"@",NULL))continue;
  if(!crSig(class_getInstanceMethod(cls,@selector(containerIdentifier)),"@",NULL))continue;
  if(!crSig(class_getInstanceMethod(cls,@selector(reloadSpecifier:animated:)),"v","@B"))continue;
  found=cls;candidates++;
  if(candidates>1)break;
 }
 free(list);
 if(candidates==1)crBind(found);
}
static void crPrefsAdded(const struct mach_header *h,intptr_t slide){
 dispatch_async(dispatch_get_main_queue(),^{crTry(NO);});
}
__attribute__((constructor)) static void crPrefsStart(void){@autoreleasepool{
 if(![NSBundle.mainBundle.bundleIdentifier isEqual:@"com.apple.Preferences"])return;
 _dyld_register_func_for_add_image(crPrefsAdded);
 [[NSNotificationCenter defaultCenter] addObserverForName:NSBundleDidLoadNotification object:nil queue:nil usingBlock:^(NSNotification *n){
  if([n.object isKindOfClass:NSBundle.class]&&[[n.object bundlePath] hasSuffix:@"/CranePrefs.bundle"]){if(NSThread.isMainThread)crTry(YES);else dispatch_async(dispatch_get_main_queue(),^{crTry(YES);});}
 }];
 if(NSThread.isMainThread)crTry(YES);else dispatch_async(dispatch_get_main_queue(),^{crTry(YES);});
}}
#endif
