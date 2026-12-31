#define CR_WRITER 1
#import "MenuText.h"
#import "Options.h"
#if __has_feature(ptrauth_calls)
#include <ptrauth.h>
#endif
#include <time.h>
#include <stdarg.h>
#include <stdio.h>
// 0.4.6: async append-only file log. Enqueue only; file IO runs on a
// serial background queue so a slow/full log can never stall SpringBoard
// main thread (share sheet / menu presentation). Size-capped.
static dispatch_queue_t crLogQueue(void){
 static dispatch_queue_t q;static dispatch_once_t once;
 dispatch_once(&once,^{q=dispatch_queue_create("com.minis.craneroute.log",DISPATCH_QUEUE_SERIAL);});
 return q;
}
static void crLog(NSString *format,...){
 @try{
  va_list ap;va_start(ap,format);
  NSString *msg=[[NSString alloc]initWithFormat:format arguments:ap];
  va_end(ap);
  time_t now=time(NULL);struct tm tmv;localtime_r(&now,&tmv);
  char ts[32];strftime(ts,sizeof(ts),"%Y-%m-%d %H:%M:%S",&tmv);
  NSString *line=[NSString stringWithFormat:@"[%s] %@\n",ts,msg];
  dispatch_async(crLogQueue(),^{
   const char *path="/var/jb/var/mobile/Library/CraneRule/craneroute.log";
   struct stat st;
   if(stat(path,&st)==0&&st.st_size>1048576)truncate(path,0);
   int fd=open(path,O_WRONLY|O_CREAT|O_APPEND|O_CLOEXEC|O_NONBLOCK,0600);
   if(fd<0)return;
   const char *bytes=line.UTF8String;
   if(bytes){ssize_t n=(ssize_t)strlen(bytes);while(n>0){ssize_t w=write(fd,bytes,(size_t)n);if(w<=0)break;bytes+=w;n-=w;}}
   close(fd);
  });
 }@catch(NSException *e){}
}

// These call sites belong to Crane 1.3.18-2 only. Leave the native handlers intact.
static uintptr_t crSBBase, crCapturePC, crActionPC, crBadgePC;
static NSString *crMenuApp;
static NSSet<NSString *> *crMenuIDs;
static uint64_t crSeenTime;
static uint64_t crTime(void){return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);}
static inline __attribute__((always_inline)) uintptr_t crCaller(void){
 void *p=__builtin_return_address(0);
#if __has_feature(ptrauth_calls)
 p=ptrauth_strip(p,ptrauth_key_return_address);
#endif
 return (uintptr_t)p;
}
static NSString *crRowCID(NSString *cid,NSString *explicitApp){
 if(!NSThread.isMainThread||!crMenuApp||crTime()-crSeenTime>1000000000ull)return nil;
 NSString *canonical=crCID(cid);
 if(!canonical||![crMenuIDs containsObject:canonical]||(explicitApp&&![explicitApp isEqual:crMenuApp]))return nil;
 return canonical;
}
static NSString *crRowTitle(NSString *title,NSString *cid,NSString *explicitApp){
 NSString *canonical=crRowCID(cid,explicitApp);
 return canonical?crMenuText(title,crMenuApp,canonical):title;
}
// 0.4.0: gate the native container handler behind a Loon bridge switch.
// Bound containers switch CR-OUT via https://cr-switch.loon/ first and
// only launch after a verified receipt; any failure shows an alert and
// does not launch.
// 0.5.0: unbound containers (DEFAULT included) no longer launch directly.
// They first query ?current=1 for the region letter CR-OUT currently
// selects, persist it as their binding (follow the current default
// state), then go through the same bound gate. Query/write failure is
// fail-closed like every other gate failure: alert, no launch. Rationale:
// launching unbound would silently run on whatever CR-OUT happens to be
// and leave the container unbound forever, so the next launch could land
// on a different region with no record; blocking keeps the invariant
// "a container only starts on a confirmed, recorded route".
static BOOL crSwitching;
static NSUInteger crGateGen;
static UIWindow *crAlertWindow;
static void crAlert(NSString *message){
 dispatch_async(dispatch_get_main_queue(),^{
  @try{
   if(crAlertWindow)return; // one at a time; never stack on system UI
   UIWindow *window=[[UIWindow alloc]initWithFrame:UIScreen.mainScreen.bounds];
   window.windowLevel=UIWindowLevelAlert+1;
   window.backgroundColor=UIColor.clearColor;
   UIViewController *vc=[UIViewController new];
   window.rootViewController=vc;
   crAlertWindow=window;
   [window makeKeyAndVisible];
   UIAlertController *a=[UIAlertController alertControllerWithTitle:@"CraneRoute" message:message preferredStyle:UIAlertControllerStyleAlert];
   [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:^(UIAlertAction *act){
    crAlertWindow.hidden=YES;crAlertWindow=nil;
   }]];
   [vc presentViewController:a animated:YES completion:nil];
   // Safety: never leave an invisible alert window capturing touches.
   dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(30*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
    if(crAlertWindow==window){window.hidden=YES;crAlertWindow=nil;}
   });
  }@catch(NSException *e){crAlertWindow=nil;}
 });
}
static void crGate(NSString *app,NSString *cid,void (^launch)(void));
// 0.5.0: auto-bind an unbound container to CR-OUT's current region, then
// re-enter crGate so the normal switch+receipt confirmation still runs
// before launch. Any failure alerts and does not launch (fail-closed).
static void crAutoBind(NSString *app,NSString *cid,void (^launch)(void)){
 if(crSwitching){crLog(@"切换进行中，拦截重复点击");crAlert(@"正在切换线路，请稍候再点。");return;}
 crSwitching=YES;
 NSUInteger gen=++crGateGen;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(4.5*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
  if(crSwitching&&gen==crGateGen){
   crSwitching=NO;crGateGen++;
   crLog(@"默认线路查询看门狗超时，复位闸门，阻止启动");
   crAlert(@"查询当前默认线路超时，未绑定容器未启动。请确认 Loon 正在运行后重试，或在设置里手动绑定线路。");
  }
 });
 NSString *nonce=NSUUID.UUID.UUIDString;
 NSString *urlString=[NSString stringWithFormat:@"https://cr-switch.loon/?current=1&nonce=%@",
  [nonce stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet]];
 NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]
  cachePolicy:NSURLRequestReloadIgnoringLocalAndRemoteCacheData timeoutInterval:3];
 [req setValue:nonce forHTTPHeaderField:@"X-CR-Nonce"];
 NSURLSessionConfiguration *cfg=NSURLSessionConfiguration.ephemeralSessionConfiguration;
 cfg.timeoutIntervalForRequest=3;cfg.timeoutIntervalForResource=3;cfg.waitsForConnectivity=NO;
 NSURLSession *session=[NSURLSession sessionWithConfiguration:cfg];
 crLog(@"未绑定容器查询当前默认线路 nonce=%@",nonce);
 [[session dataTaskWithRequest:req completionHandler:^(NSData *data,NSURLResponse *resp,NSError *err){
  NSString *letter=nil,*selected=nil;
  if(!err&&data.length&&data.length<4096){
   id json=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
   if([json isKindOfClass:NSDictionary.class]&&[json[@"ok"] isEqual:@YES]&&[json[@"nonce"] isEqual:nonce]){
    id cur=json[@"current"];
    if([cur isKindOfClass:NSString.class]&&[cur length]==1){
     unichar c=[cur characterAtIndex:0];
     if(c>='a'&&c<='h')letter=cur;
    }
    if([json[@"selected"] isKindOfClass:NSString.class])selected=json[@"selected"];
   }
  }
  dispatch_async(dispatch_get_main_queue(),^{
   if(gen!=crGateGen)return; // watchdog already resolved this attempt
   crSwitching=NO;crGateGen++;
   if(!letter){
    crLog(@"默认线路查询失败 err=%@ status=%ld，阻止启动",err.localizedDescription?:@"-",
     (long)[resp isKindOfClass:NSHTTPURLResponse.class]?((NSHTTPURLResponse*)resp).statusCode:0);
    crAlert(@"无法获取当前默认线路（CR-OUT），未绑定容器未启动。请确认 Loon 正在运行且 CR-Bridge 脚本已更新，或在设置里手动绑定线路。");
    return;
   }
   // crWrite with old=nil is compare-and-swap: it refuses to overwrite a
   // binding written meanwhile (e.g. manually in Settings).
   if(crWrite(app,cid,nil,letter)){
    crLog(@"未绑定容器自动绑定 %@（跟随当前状态）selected=%@",letter,selected?:@"-");
   }else{
    NSString *now=nil;CRState st=crLookup(app,cid,&now);
    if(st!=CRPaired||!now){
     crLog(@"自动绑定写入失败 app=%@ cid=%@ letter=%@，阻止启动",app,cid,letter);
     crAlert([NSString stringWithFormat:@"自动绑定线路 %@ 写入失败，未启动容器。请到设置里手动绑定。",letter]);
     return;
    }
    crLog(@"自动绑定时容器已有绑定 %@，按已有绑定走闸门",now);
   }
   crGate(app,cid,launch);
  });
 }] resume];
 [session finishTasksAndInvalidate];
}
static void crGate(NSString *app,NSString *cid,void (^launch)(void)){
 NSString *label=nil;CRState state=crLookup(app,cid,&label);
 crLog(@"点击容器 app=%@ cid=%@ 绑定状态=%d label=%@",app,cid,(int)state,label?:@"-");
 if(state==CRUnset){crAutoBind(app,cid,launch);return;}
 if(state!=CRPaired||!label){crLog(@"绑定不可读，阻止启动");crAlert(@"容器线路绑定不可读，未启动容器。");return;}
 if(crSwitching){crLog(@"切换进行中，拦截重复点击");crAlert(@"正在切换线路，请稍候再点。");return;}
 crSwitching=YES;
 NSUInteger gen=++crGateGen;
 // Watchdog: a lost completion must never wedge the gate (or SB UI) forever.
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(4.5*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
  if(crSwitching&&gen==crGateGen){
   crSwitching=NO;crGateGen++;
   crLog(@"桥接看门狗超时，复位闸门，阻止启动");
   crAlert(@"线路切换超时，未启动容器。");
  }
 });
 NSString *nonce=NSUUID.UUID.UUIDString;
 NSString *urlString=[NSString stringWithFormat:@"https://cr-switch.loon/?route=%@&nonce=%@",
  [label stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet],
  [nonce stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet]];
 NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]
  cachePolicy:NSURLRequestReloadIgnoringLocalAndRemoteCacheData timeoutInterval:3];
 [req setValue:label forHTTPHeaderField:@"X-CR-Route"];
 [req setValue:nonce forHTTPHeaderField:@"X-CR-Nonce"];
 NSURLSessionConfiguration *cfg=NSURLSessionConfiguration.ephemeralSessionConfiguration;
 cfg.timeoutIntervalForRequest=3;cfg.timeoutIntervalForResource=3;cfg.waitsForConnectivity=NO;
 NSURLSession *session=[NSURLSession sessionWithConfiguration:cfg];
 crLog(@"桥接请求 route=%@ nonce=%@",label,nonce);
 [[session dataTaskWithRequest:req completionHandler:^(NSData *data,NSURLResponse *resp,NSError *err){
  BOOL ok=NO;
  if(!err&&data.length&&data.length<4096){
   id json=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
   if([json isKindOfClass:NSDictionary.class])
    ok=[json[@"ok"] isEqual:@YES]&&[json[@"nonce"] isEqual:nonce];
  }
  dispatch_async(dispatch_get_main_queue(),^{
   if(gen!=crGateGen)return; // watchdog already resolved this attempt
   crSwitching=NO;crGateGen++;
   crLog(@"桥接结果 ok=%d err=%@ status=%ld，%@",ok,err.localizedDescription?:@"-",(long)[resp isKindOfClass:NSHTTPURLResponse.class]?((NSHTTPURLResponse*)resp).statusCode:0,ok?@"放行启动":@"阻止启动");
   if(ok)dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.35*NSEC_PER_SEC)),dispatch_get_main_queue(),^{launch();});
   else crAlert([NSString stringWithFormat:@"线路 %@ 切换未确认（Loon 未响应或回执不符），未启动容器。",label]);
  });
 }] resume];
 [session finishTasksAndInvalidate];
}
static id crWrapHandler(id handler,NSString *cid,NSString *explicitApp){
 NSString *canonical=crRowCID(cid,explicitApp);
 if(!canonical||!handler)return handler;
 NSString *app=[crMenuApp copy];
 crLog(@"包装菜单 handler app=%@ cid=%@",app,canonical);
 void (^orig)(id)=[handler copy];
 return [^(id action){crGate(app,canonical,^{orig(action);});} copy];
}
// 0.4.4: Crane's ask-on-launch picker (_handleAppLaunchContainerPicker in
// CraneSB) builds one UIAlertAction per container. Its handler block
// captures containerID at +0x20 and applicationID at +0x30 (verified in
// both arm64 and arm64e slices of Crane 1.3.18-2). Hook the UIAlertAction
// factory but act only when the caller PC and the block invoke pointer
// match that exact call site; decorate the title and gate the handler
// exactly like the long-press menu. All other callers pass through.
static uintptr_t crPickerPC,crPickerBlockPC;
static uintptr_t crAddFieldPC,crCreateActionPC,crCreateBlockPC;
static char crRouteFieldKey,crRoutePickerKey;
static NSString *crPendingApp,*crPendingLabel;
static uint64_t crPendingTime;
typedef id (*CRAlertMaker)(id,SEL,id,NSInteger,id);
static CRAlertMaker crOrigAlert;
static id crAlertAction(id self,SEL cmd,NSString *title,NSInteger style,id handler){
 uintptr_t caller=crCaller();
 if(caller==crCreateActionPC&&handler)@try{
  uintptr_t *words=(uintptr_t *)(__bridge void *)handler;
  uintptr_t invoke=words[2]&0x00007fffffffffffULL;
  if(invoke==crCreateBlockPC){
   id alert=(__bridge id)(void *)words[4];
   id item=(__bridge id)(void *)words[5];
   UITextField *routeField=objc_getAssociatedObject(alert,&crRouteFieldKey);
   if(routeField&&[item respondsToSelector:sel_registerName("applicationID")]){
    void (^orig)(id)=[handler copy];
    handler=[^(id action){
     @try{
      NSString *app=[item performSelector:sel_registerName("applicationID")];
      NSString *label=crLabelFromText(routeField.text);
      crPendingApp=crApp(app)?[app copy]:nil;
      crPendingLabel=crPendingApp?label:nil;
      crPendingTime=crTime();
      crLog(@"新增容器创建点击 app=%@ label=%@",app,label?:@"不绑定");
     }@catch(NSException *e){crPendingApp=nil;crPendingLabel=nil;}
     orig(action);
    } copy];
   }
  }
 }@catch(NSException *e){}
 if(caller==crPickerPC&&handler)@try{
  uintptr_t *words=(uintptr_t *)(__bridge void *)handler;
  uintptr_t invoke=words[2]&0x00007fffffffffffULL;
  if(invoke==crPickerBlockPC){
   id cid=(__bridge id)(void *)words[4];
   id app=(__bridge id)(void *)words[6];
   NSString *canonical=crCID(cid);
   if(canonical&&crApp(app)){
    title=crMenuText(title,app,canonical);
    void (^orig)(id)=[handler copy];
    NSString *appCopy=[app copy];
    handler=[^(id action){crGate(appCopy,canonical,^{orig(action);});} copy];
    crLog(@"包装启动选择菜单 handler app=%@ cid=%@",appCopy,canonical);
   }else crLog(@"启动选择菜单捕获校验失败 app=%@ cid=%@",app,cid);
  }
 }@catch(NSException *e){}
 return crOrigAlert(self,cmd,title,style,handler);
}
// 0.4.5: route picker in Crane's new-container alert (CRNewContainerAlert
// configure:requirePasscodeForActions: in CraneSB). That method adds one
// name text field, then a create action whose handler block captures the
// alert at +0x20 and the alert item (with applicationID) at +0x28, and
// calls -[CraneManager createNewContainerWithName:forApplicationWithIdentifier:]
// which returns the new container identifier. We hook exactly those three
// points with caller-PC / block-invoke guards (Crane 1.3.18-2 only):
// add a second text field with a UIPickerView input, remember the chosen
// label when create is tapped, and write the binding when the manager
// returns the new container ID. Any mismatch passes through untouched.
typedef void (*CRAddField)(id,SEL,id);
static CRAddField crOrigAddField;
static void crAddFieldHook(id self,SEL cmd,id handler){
 crOrigAddField(self,cmd,handler);
 if(crCaller()!=crAddFieldPC)return;
 @try{
  UIAlertController *alert=(UIAlertController *)self;
  if(alert.textFields.count!=1)return;
  __block UITextField *routeField=nil;
  __block CRRoutePicker *picker=nil;
  crOrigAddField(self,cmd,^(UITextField *tf){
   routeField=tf;tf.placeholder=@"代理策略（点选）";
   picker=crAttachRoutePicker(tf,nil);
  });
  objc_setAssociatedObject(alert,&crRouteFieldKey,routeField,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  objc_setAssociatedObject(alert,&crRoutePickerKey,picker,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  crLog(@"新增容器弹窗已加入代理策略选择");
 }@catch(NSException *e){crLog(@"新增容器弹窗加策略选择失败 %@",e.reason);}
}
typedef id (*CRCreateContainer)(id,SEL,id,id);
static CRCreateContainer crOrigCreate;
static id crCreateHook(id self,SEL cmd,NSString *name,NSString *app){
 id cid=crOrigCreate(self,cmd,name,app);
 @try{
  if(crPendingLabel&&[app isEqual:crPendingApp]&&crTime()-crPendingTime<10000000000ull){
   NSString *canonical=crCID(cid);
   if(canonical){
    NSString *old=nil;CRState st=crLookup(app,canonical,&old);
    BOOL ok=(st==CRUnset)&&crWrite(app,canonical,nil,crPendingLabel);
    crLog(@"新容器绑定 app=%@ cid=%@ label=%@ ok=%d",app,canonical,crPendingLabel,ok);
    if(!ok)crAlert([NSString stringWithFormat:@"容器已创建，但线路 %@ 绑定写入失败，请到设置里手动绑定。",crPendingLabel]);
   }else{
    crLog(@"新容器创建未返回有效 cid app=%@ label=%@",app,crPendingLabel);
    crAlert(@"容器创建结果未知，线路绑定未写入，请到设置里手动绑定。");
   }
  }
 }@catch(NSException *e){}
 crPendingApp=nil;crPendingLabel=nil;
 return cid;
}
typedef id (*CRSettingsGetter)(id,SEL,id);
typedef id (*CRActionMaker)(id,SEL,id,id,id,id);
typedef id (*CRBadgeMaker)(id,SEL,id,id,id,id,id,id);
static CRSettingsGetter crOrigSettings;
static CRActionMaker crOrigAction;
static CRBadgeMaker crOrigBadge;
static id crObserve(id self,SEL sel,NSString *app){
 uintptr_t caller=crCaller();
 id result=crOrigSettings(self,sel,app);
 if(caller!=crCapturePC||!NSThread.isMainThread)return result;
 crMenuApp=nil;crMenuIDs=nil;
 @try{
  if(!crApp(app)||![result isKindOfClass:NSDictionary.class])return result;
  NSArray *containers=result[@"Containers"];
  if(![containers isKindOfClass:NSArray.class]||!containers.count||containers.count>256)return result;
  NSMutableSet *ids=[NSMutableSet set];
  for(id item in containers){
   if(![item isKindOfClass:NSDictionary.class])continue;
   NSString *cid=crCID(item[@"identifier"]);if(cid)[ids addObject:cid];
  }
  if(ids.count){crMenuApp=[app copy];crMenuIDs=[ids copy];crSeenTime=crTime();}
 }@catch(NSException *e){crMenuApp=nil;crMenuIDs=nil;}
 return result;
}
static id crAction(id self,SEL cmd,NSString *title,id image,NSString *identifier,id handler){
 if(crCaller()==crActionPC) @try{title=crRowTitle(title,identifier,nil);handler=crWrapHandler(handler,identifier,nil);} @catch(NSException *e){}
 return crOrigAction(self,cmd,title,image,identifier,handler);
}
static id crBadge(id self,SEL cmd,NSString *title,id badge,id image,NSString *identifier,NSString *app,id handler){
 if(crCaller()==crBadgePC) @try{if(crApp(app)){title=crRowTitle(title,identifier,app);handler=crWrapHandler(handler,identifier,app);}} @catch(NSException *e){}
 return crOrigBadge(self,cmd,title,badge,image,identifier,app,handler);
}
#ifndef CR_LAB
static NSString *const crSB64=@"876E1F28-97D7-300C-9287-EFEF45CD9B88";
static NSString *const crSBE=@"D37F5643-0736-3D40-8DC9-E7DBD7F13C15";
static void crMenuBind(void){
 if(crSBBase||!NSThread.isMainThread)return;
 Class badge=objc_lookUpClass("CRBadgeAction"),mgr=objc_lookUpClass("CraneManager");
 if(!badge||!mgr){crLog(@"守卫失败：CRBadgeAction/CraneManager 类未找到 badge=%p mgr=%p",badge,mgr);return;}
 const char *bp=class_getImageName(badge),*mp=class_getImageName(mgr);
 if(!bp||!mp||!strstr(bp,"/CraneSB.dylib")||!strstr(mp,"/libcrane.dylib")){crLog(@"守卫失败：镜像路径不符 bp=%s mp=%s",bp?:"(null)",mp?:"(null)");return;}
 const struct mach_header *sb=NULL,*lib=NULL;
 for(uint32_t i=0;i<_dyld_image_count();i++){
  const char *p=_dyld_get_image_name(i);if(!p)continue;
  if(!strcmp(p,bp))sb=_dyld_get_image_header(i);
  if(!strcmp(p,mp))lib=_dyld_get_image_header(i);
 }
 if(!crExact(sb,crSB64,crSBE)||!crExact(lib,@"7FB19E19-C075-38CA-BE63-3F1857060A8F",@"D788F33D-CB94-339A-8228-9186C1D6449F")){crLog(@"守卫失败：CraneSB/libcrane UUID 不匹配 sb=%p lib=%p",sb,lib);return;}
 BOOL pac=(sb->cpusubtype&0xff)==2;
 Method m=class_getInstanceMethod(mgr,sel_registerName("applicationSettingsForApplicationWithIdentifier:"));
 Method a=class_getClassMethod(UIAction.class,@selector(actionWithTitle:image:identifier:handler:));
 Method b=class_getClassMethod(badge,sel_registerName("actionWithTitle:badgeText:image:identifier:associatedApplicationIdentifier:handler:"));
 Method p=class_getClassMethod(UIAlertAction.class,@selector(actionWithTitle:style:handler:));
 if(!crABI(m,"@24@0:8@16")||!crABI(a,"@48@0:8@16@24@32@?40")||!crABI(b,"@64@0:8@16@24@32@40@48@?56")||!crABI(p,"@40@0:8@16q24@?32")){crLog(@"守卫失败：方法 ABI 不匹配");return;}
 IMP mi=method_getImplementation(m),ai=method_getImplementation(a),bi=method_getImplementation(b),pi=method_getImplementation(p);
 if(!mi||!ai||!bi||!pi||mi==(IMP)crObserve||ai==(IMP)crAction||bi==(IMP)crBadge||pi==(IMP)crAlertAction){crLog(@"守卫失败：IMP 为空或已绑定");return;}
 crOrigSettings=(CRSettingsGetter)mi;crOrigAction=(CRActionMaker)ai;crOrigBadge=(CRBadgeMaker)bi;crOrigAlert=(CRAlertMaker)pi;
 crSBBase=(uintptr_t)sb;
 crCapturePC=crSBBase+(pac?0xf93c:0xeaf4);
 crActionPC=crSBBase+(pac?0xfc50:0xedbc);
 crBadgePC=crSBBase+(pac?0xfc18:0xed84);
 crPickerPC=crSBBase+(pac?0xeec0:0xe14c);
 crPickerBlockPC=crSBBase+(pac?0xf108:0xe394);
 crAddFieldPC=crSBBase+(pac?0x637c:0x605c);
 crCreateActionPC=crSBBase+(pac?0x6418:0x60e0);
 crCreateBlockPC=crSBBase+(pac?0x6570:0x6208);
 method_setImplementation(m,(IMP)crObserve);
 method_setImplementation(a,(IMP)crAction);
 method_setImplementation(b,(IMP)crBadge);
 method_setImplementation(p,(IMP)crAlertAction);
 crLog(@"守卫通过，菜单 hook 已绑定 pac=%d",pac);
 // 0.4.5 new-container route picker: optional, never break the menu hooks.
 @try{
  Method f=class_getInstanceMethod(UIAlertController.class,@selector(addTextFieldWithConfigurationHandler:));
  Method cc=class_getInstanceMethod(mgr,sel_registerName("createNewContainerWithName:forApplicationWithIdentifier:"));
  IMP fi=f?method_getImplementation(f):NULL,ci=cc?method_getImplementation(cc):NULL;
  if(fi&&ci&&fi!=(IMP)crAddFieldHook&&ci!=(IMP)crCreateHook){
   crOrigAddField=(CRAddField)fi;crOrigCreate=(CRCreateContainer)ci;
   method_setImplementation(f,(IMP)crAddFieldHook);
   method_setImplementation(cc,(IMP)crCreateHook);
   crLog(@"新增容器策略选择 hook 已绑定 addFieldABI=%s createABI=%s",
    f?method_getTypeEncoding(f):"-",cc?method_getTypeEncoding(cc):"-");
  }else crLog(@"新增容器策略选择 hook 未绑定 f=%p cc=%p",f,cc);
 }@catch(NSException *e){crLog(@"新增容器策略选择 hook 绑定异常 %@",e.reason);}
}
static void crMenuImage(const struct mach_header *h,intptr_t slide){
 static const uint8_t a[]={0x87,0x6e,0x1f,0x28,0x97,0xd7,0x30,0x0c,0x92,0x87,0xef,0xef,0x45,0xcd,0x9b,0x88};
 static const uint8_t b[]={0xd3,0x7f,0x56,0x43,0x07,0x36,0x3d,0x40,0x8d,0xc9,0xe7,0xdb,0xd7,0xf1,0x3c,0x15};
 const uint8_t *id=crUUID(h);
 if(id&&(!memcmp(id,a,16)||!memcmp(id,b,16)))dispatch_async(dispatch_get_main_queue(),^{crMenuBind();});
}
__attribute__((constructor)) static void crMenuStart(void){@autoreleasepool{
 if(![NSBundle.mainBundle.bundleIdentifier isEqual:@"com.apple.springboard"])return;
 crLog(@"ZZCraneRuleMenu dylib 已加载 0.5.0");
 _dyld_register_func_for_add_image(crMenuImage);
 // Wait until the loader has returned before inspecting Objective-C classes.
 dispatch_async(dispatch_get_main_queue(),^{crMenuBind();});
}}
#endif
