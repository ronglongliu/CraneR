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
@property(nonatomic,weak) id<CRPS> nativeName, row, group, fbRow, defRow, outRow;
@property(nonatomic,copy) NSString *app, *cid, *token;
@property(nonatomic) CRState state;
- (BOOL)live;
- (void)edit;
- (void)editFallback;
- (void)editDefaults;
- (void)editOutLink;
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
 UIAlertController *a=[UIAlertController alertControllerWithTitle:@"Loon 线路标识" message:@"分级选择：类型 → 代号/配置档 → 该组真实组员。每次打开都向 Loon 重新拉取最新策略组员。保存后，从桌面菜单启动该容器时会先切换 Loon 线路，切换失败不启动。" preferredStyle:UIAlertControllerStyleAlert];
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

static NSString *crFallbackTitle(NSString *setting){
 if([setting isEqual:@"prev"])return @"退出容器后回退：各规则组默认状态";
 if([setting length]==1)return [NSString stringWithFormat:@"退出容器后回退：%@ 地区",setting];
 return @"退出容器后回退：关";
}
@implementation CRRuleRows (CRFallback)
- (void)editFallback{
 UIViewController<CRPPage> *v=self.vc;
 if(![self live]||!v.viewIfLoaded.window||v.presentedViewController||v.navigationController.topViewController!=v)return;
 UIAlertController *a=[UIAlertController alertControllerWithTitle:@"退出容器后回退策略" message:@"全局设置（所有容器共用）。开启后，容器 App 被从任务中心上滑清理（进程退出）时，自动把被切换的每个 CR 规则组切回它自己对应的默认状态（不是统一 CR-OUT 默认）；切后台、锁屏、回桌面不回退，系统回收进程也不回退。默认关。" preferredStyle:UIAlertControllerStyleActionSheet];
 __weak typeof(self) weakSelf=self;
 crFetchOptions(^(NSDictionary *data){
  CRRuleRows *r0=weakSelf;UIViewController *vc0=r0.vc;
  if(!r0||![r0 live]||!vc0.viewIfLoaded.window||vc0.presentedViewController)return;
  NSDictionary *opts=data?:crCurrentOptionData();
  NSMutableArray *options=[NSMutableArray arrayWithObjects:
   @[@"off",@"关（不回退）"],@[@"prev",@"回退到各规则组默认状态（启动前各自选中）"],nil];
  for(NSDictionary *region in opts[@"regions"]){
   NSString *letter=region[@"id"];
   if([letter length]==1)
    [options addObject:@[letter,[NSString stringWithFormat:@"全部组回退到 %@",region[@"label"]]]];
  }
  NSString *current=crFallbackSetting();
  for(NSArray *opt in options){
   NSString *value=opt[0];
   NSString *title=[value isEqual:current]?[opt[1] stringByAppendingString:@" \u2713"]:opt[1];
   [a addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *x){
    CRRuleRows *r=weakSelf;if(!r)return;
    if(!crWriteFallback(value)){dispatch_async(dispatch_get_main_queue(),^{[weakSelf notice:@"回退设置未保存，请重试。"];});return;}
    [r.fbRow setName:crFallbackTitle(value)];
    dispatch_async(dispatch_get_main_queue(),^{CRRuleRows *row=weakSelf;if([row live]&&row.vc.viewIfLoaded.window&&row.fbRow)[row.vc reloadSpecifier:row.fbRow animated:NO];});
   }]];
  }
  [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
  a.popoverPresentationController.sourceView=vc0.view;
  a.popoverPresentationController.sourceRect=CGRectMake(vc0.view.bounds.size.width/2,vc0.view.bounds.size.height/2,1,1);
  [vc0 presentViewController:a animated:YES completion:nil];
 });
}
@end

static void crBridgePrefs(NSString *query,void (^completion)(NSDictionary *json)){
 NSString *nonce=NSUUID.UUID.UUIDString;
 NSString *url=[NSString stringWithFormat:@"https://cr-switch.loon/?%@&nonce=%@",query,nonce];
 NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]
  cachePolicy:NSURLRequestReloadIgnoringLocalAndRemoteCacheData timeoutInterval:3];
 NSURLSessionConfiguration *cfg=NSURLSessionConfiguration.ephemeralSessionConfiguration;
 cfg.timeoutIntervalForRequest=3;cfg.timeoutIntervalForResource=3;cfg.waitsForConnectivity=NO;
 NSURLSession *session=[NSURLSession sessionWithConfiguration:cfg];
 [[session dataTaskWithRequest:req completionHandler:^(NSData *data,NSURLResponse *resp,NSError *err){
  NSDictionary *json=nil;
  if(!err&&data.length&&data.length<262144){
   id parsed=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
   if([parsed isKindOfClass:NSDictionary.class]&&[parsed[@"ok"] isEqual:@YES]&&[parsed[@"nonce"] isEqual:nonce])json=parsed;
  }
  dispatch_async(dispatch_get_main_queue(),^{completion(json);});
 }] resume];
 [session finishTasksAndInvalidate];
}
static NSString *crOutLinkTitle(BOOL on){
 return on?@"连带切换 CR-OUT：开":@"连带切换 CR-OUT：关";
}
@implementation CRRuleRows (CROutLink)
- (void)editOutLink{
 UIViewController<CRPPage> *v=self.vc;
 if(![self live]||!v.viewIfLoaded.window||v.presentedViewController||v.navigationController.topViewController!=v)return;
 UIAlertController *a=[UIAlertController alertControllerWithTitle:@"连带切换 CR-OUT" message:@"全局设置（所有容器共用），默认开。开：按规则绑定（如 ai-b）同时切对应 CR 组和 CR-OUT，未被规则命中的流量也走同一地区。关：按规则绑定只切对应 CR 组，不动 CR-OUT。纯地区绑定（a–h）、配置档、未绑定恢复默认表、退出回退不受此开关影响。" preferredStyle:UIAlertControllerStyleActionSheet];
 BOOL current=crOutLinkSetting();
 __weak typeof(self) weakSelf=self;
 for(NSNumber *num in @[@YES,@NO]){
  BOOL on=num.boolValue;
  NSString *title=[(on?@"开（连带切 CR-OUT）":@"关（只切对应 CR 组）") stringByAppendingString:on==current?@" \u2713":@""];
  [a addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction *x){
   CRRuleRows *r=weakSelf;if(!r)return;
   if(!crWriteOutLink(on)){dispatch_async(dispatch_get_main_queue(),^{[weakSelf notice:@"连带切换设置未保存，请重试。"];});return;}
   [r.outRow setName:crOutLinkTitle(on)];
   dispatch_async(dispatch_get_main_queue(),^{CRRuleRows *row=weakSelf;if([row live]&&row.vc.viewIfLoaded.window&&row.outRow)[row.vc reloadSpecifier:row.outRow animated:NO];});
  }]];
 }
 [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
 a.popoverPresentationController.sourceView=v.view;
 a.popoverPresentationController.sourceRect=CGRectMake(v.view.bounds.size.width/2,v.view.bounds.size.height/2,1,1);
 [v presentViewController:a animated:YES completion:nil];
}
@end
@implementation CRRuleRows (CRDefaults)
- (void)editDefaults{
 UIViewController<CRPPage> *v=self.vc;
 if(![self live]||!v.viewIfLoaded.window||v.presentedViewController||v.navigationController.topViewController!=v)return;
 __weak typeof(self) weakSelf=self;
 crFetchOptions(^(NSDictionary *data){
  NSDictionary *opts=data?:crCurrentOptionData();
  crBridgePrefs(@"defaults-table=1",^(NSDictionary *json){
   CRRuleRows *r=weakSelf;UIViewController *vc=r.vc;
   if(!r||![r live]||!vc.viewIfLoaded.window||vc.presentedViewController)return;
   if(!json){[r notice:@"无法读取各组默认表，请确认 Loon 正在运行且 CR-Bridge 脚本已更新。"];return;}
   NSDictionary *defaults=[json[@"groups"] isKindOfClass:NSDictionary.class]?json[@"groups"]:@{};
   UIAlertController *a=[UIAlertController alertControllerWithTitle:@"各规则组默认状态" message:@"逐组设置每个 CR 规则组的默认地区。未绑定容器跟随与退出回退都以这张默认表为准。选项来自动态列表（CR-Bridge ?list=1）。" preferredStyle:UIAlertControllerStyleActionSheet];
   for(NSDictionary *code in opts[@"codes"]){
    NSString *group=code[@"group"]?:code[@"label"];
    NSString *cur=defaults[group]?:@"-";
    [a addAction:[UIAlertAction actionWithTitle:[NSString stringWithFormat:@"%@ · 默认 %@",group,cur]
     style:UIAlertActionStyleDefault handler:^(UIAlertAction *x){
      CRRuleRows *row=weakSelf;UIViewController *vc2=row.vc;
      if(!row||![row live]||!vc2.viewIfLoaded.window)return;
      UIAlertController *b=[UIAlertController alertControllerWithTitle:group message:@"选择该组默认组员（Loon 当前真实成员）" preferredStyle:UIAlertControllerStyleActionSheet];
      NSArray *groupMembers=[code[@"members"] isKindOfClass:NSArray.class]&&[code[@"members"] count]?code[@"members"]:opts[@"regions"];
      for(NSDictionary *region in groupMembers){
       NSString *letter=region[@"id"];
       [b addAction:[UIAlertAction actionWithTitle:region[@"label"] style:UIAlertActionStyleDefault handler:^(UIAlertAction *y){
        NSString *q=[NSString stringWithFormat:@"set-default-group=%@&value=%@",
         [group stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet],letter];
        crBridgePrefs(q,^(NSDictionary *res){
         CRRuleRows *row2=weakSelf;
         if(row2)[row2 notice:res?[NSString stringWithFormat:@"%@ 默认已设为 %@",group,region[@"label"]]:@"默认设置保存失败，请确认 Loon 正在运行。"];
        });
       }]];
      }
      [b addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
      b.popoverPresentationController.sourceView=vc2.view;
      b.popoverPresentationController.sourceRect=CGRectMake(vc2.view.bounds.size.width/2,vc2.view.bounds.size.height/2,1,1);
      [vc2 presentViewController:b animated:YES completion:nil];
     }]];
   }
   [a addAction:[UIAlertAction actionWithTitle:@"完成" style:UIAlertActionStyleCancel handler:nil]];
   a.popoverPresentationController.sourceView=vc.view;
   a.popoverPresentationController.sourceRect=CGRectMake(vc.view.bounds.size.width/2,vc.view.bounds.size.height/2,1,1);
   [vc presentViewController:a animated:YES completion:nil];
  });
 });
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
 if(old&&old.list==list){id row=old.row,group=old.group,fb=old.fbRow,def=old.defRow,out=old.outRow;if(row)[list removeObjectIdenticalTo:row];if(group)[list removeObjectIdenticalTo:group];if(fb)[list removeObjectIdenticalTo:fb];if(def)[list removeObjectIdenticalTo:def];if(out)[list removeObjectIdenticalTo:out];}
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
 id<CRPS> fbRow=[c preferenceSpecifierNamed:crFallbackTitle(crFallbackSetting()) target:r set:NULL get:NULL detail:Nil cell:13 edit:Nil];
 if(!fbRow)return NO;
 [fbRow setButtonAction:@selector(editFallback)];r.fbRow=fbRow;
 id<CRPS> defRow=[c preferenceSpecifierNamed:@"各规则组默认状态（逐组设置）" target:r set:NULL get:NULL detail:Nil cell:13 edit:Nil];
 if(!defRow)return NO;
 [defRow setButtonAction:@selector(editDefaults)];r.defRow=defRow;
 id<CRPS> outRow=[c preferenceSpecifierNamed:crOutLinkTitle(crOutLinkSetting()) target:r set:NULL get:NULL detail:Nil cell:13 edit:Nil];
 if(!outRow)return NO;
 [outRow setButtonAction:@selector(editOutLink)];r.outRow=outRow;
 [row setButtonAction:@selector(edit)];r.row=row;r.group=group;
 objc_setAssociatedObject(v,&crAnchor,r,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
 [list addObjectsFromArray:@[group,row,outRow,fbRow,defRow]];return YES;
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
