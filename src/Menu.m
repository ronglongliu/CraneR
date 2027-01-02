#define CR_WRITER 1
#import "MenuText.h"
#import "Options.h"
#if __has_feature(ptrauth_calls)
#include <ptrauth.h>
#endif
#include <time.h>
#include <stdarg.h>
#include <stdio.h>
// 0.6.0: Crane version binding removed. Design (see docs/VERSION-AGNOSTIC.md):
//  - No image UUID is a gate any more. The known 1.3.18-2 UUIDs only enable
//    an exact caller-PC / block-capture fast path; every feature also has a
//    version-agnostic feature path and degrades independently on mismatch.
//  - Feature discrimination, strongest first: Crane's own classes
//    (CRBadgeAction) and official libCrane API (CraneManager settings /
//    containerIdentifiers / active+setActive / createNewContainer /
//    CraneManagerObserver); then "caller PC and/or block invoke lies inside
//    the CraneSB image" (image range from dyld, no offsets); then argument
//    and block-capture semantics validated against the official API
//    (identifier is a container of that app). System menus/alerts fail all
//    of these and pass through untouched.
//  - Observer + setActive hooks are a post-hoc safety net (补切) for launch
//    paths the gate did not wrap; they cannot veto a launch, so the gate
//    remains the only fail-closed path.
// Async append-only file log (0.4.6): enqueue only, IO on a serial queue.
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

static uint64_t crTime(void){return clock_gettime_nsec_np(CLOCK_UPTIME_RAW);}
static inline __attribute__((always_inline)) uintptr_t crCaller(void){
 void *p=__builtin_return_address(0);
#if __has_feature(ptrauth_calls)
 p=ptrauth_strip(p,ptrauth_key_return_address);
#endif
 return (uintptr_t)p;
}
// CraneSB image range + optional exact fast-path PCs (known UUID only).
static uintptr_t crSBBase,crSBEnd;
static uintptr_t crCapturePC,crActionPC,crBadgePC,crPickerPC,crPickerBlockPC;
static uintptr_t crAddFieldPC,crCreateActionPC,crCreateBlockPC;
static BOOL crExactMode;
static id crMgr; // CraneManager sharedManager, via official API
static NSString *crMenuApp;
static NSSet<NSString *> *crMenuIDs;
static uint64_t crSeenTime;
static BOOL crFromCrane(uintptr_t pc){return crInRange(pc,crSBBase,crSBEnd);}
// Typed objc_msgSend casts for dynamic libCrane calls (ARC-safe, unlike
// performSelector with unknown selectors).
static id crCall0(id obj,SEL sel){return ((id (*)(id,SEL))objc_msgSend)(obj,sel);}
static id crCall1(id obj,SEL sel,id arg){return ((id (*)(id,SEL,id))objc_msgSend)(obj,sel,arg);}

// Container membership, verified through the official libCrane API
// (containerIdentifiersOfApplicationWithIdentifier:), falling back to the
// applicationSettings dictionary shape. Cached 2s per app (menu builds
// query once per row). Returns nil when membership cannot be verified;
// feature paths then refuse to wrap rather than guess.
static NSMutableDictionary *crMemberCache;
static NSSet *crIDsFromSettings(id result){
 if(![result isKindOfClass:NSDictionary.class])return nil;
 id containers=((NSDictionary *)result)[@"Containers"];
 if(![containers isKindOfClass:NSArray.class]||[containers count]>256)return nil;
 NSMutableSet *ids=[NSMutableSet set];
 for(id item in containers){
  NSString *cid=nil;
  if([item isKindOfClass:NSDictionary.class])cid=crCID(item[@"identifier"]);
  else cid=crCID(item);
  if(cid)[ids addObject:cid];
 }
 return ids.count?ids:nil;
}
typedef id (*CRSettingsGetter)(id,SEL,id);
static CRSettingsGetter crOrigSettings;
static NSSet *crContainerIDs(NSString *app){
 if(!crApp(app))return nil;
 if(crMenuApp&&[app isEqual:crMenuApp]&&crMenuIDs&&crTime()-crSeenTime<2000000000ull)return crMenuIDs;
 if(!crMemberCache)crMemberCache=[NSMutableDictionary dictionary];
 NSDictionary *hit=crMemberCache[app];
 if(hit&&crTime()-[hit[@"t"] unsignedLongLongValue]<2000000000ull)return hit[@"ids"];
 NSSet *ids=nil;
 @try{
  SEL sel=sel_registerName("containerIdentifiersOfApplicationWithIdentifier:");
  if(crMgr&&[crMgr respondsToSelector:sel]){
   id list=crCall1(crMgr,sel,app);
   if([list isKindOfClass:NSArray.class]&&[list count]<=256){
    NSMutableSet *s=[NSMutableSet set];
    for(id item in list){NSString *cid=crCID(item);if(cid)[s addObject:cid];}
    if(s.count)ids=s;
   }
  }
  if(!ids&&crMgr&&crOrigSettings)ids=crIDsFromSettings(crOrigSettings(crMgr,sel_registerName("applicationSettingsForApplicationWithIdentifier:"),app));
 }@catch(NSException *e){ids=nil;}
 if(ids)crMemberCache[app]=@{@"ids":ids,@"t":@(crTime())};
 return ids;
}
static BOOL crIsContainer(NSString *app,NSString *cid){
 NSString *canonical=crCID(cid);
 if(!crApp(app)||!canonical)return NO;
 NSSet *ids=crContainerIDs(app);
 if(!ids){
  if(![canonical isEqual:@"DEFAULT"]||!crMgr)return NO;
  @try{
   SEL sel=sel_registerName("isApplicationSupportedByCrane:");
   return [crMgr respondsToSelector:sel]&&((BOOL (*)(id,SEL,id))objc_msgSend)(crMgr,sel,app);
  }@catch(NSException *e){return NO;}
 }
 if([ids containsObject:canonical])return YES;
 // DEFAULT is a container of every supported app even when the official
 // list only enumerates non-default containers.
 return [canonical isEqual:@"DEFAULT"]&&ids.count>0;
}
static NSString *crRowCID(NSString *cid,NSString *explicitApp){
 if(!NSThread.isMainThread)return nil;
 NSString *canonical=crCID(cid);
 if(!canonical)return nil;
 if(explicitApp){
  if(!crApp(explicitApp))return nil;
  if(crIsContainer(explicitApp,canonical))return canonical;
  // Exact-mode fallback: fresh menu context from the settings call that
  // built this very menu (0.5.0 behaviour), no membership API needed.
  if(crExactMode&&crMenuApp&&[explicitApp isEqual:crMenuApp]&&crTime()-crSeenTime<1000000000ull&&[crMenuIDs containsObject:canonical])return canonical;
  return nil;
 }
 if(!crMenuApp||crTime()-crSeenTime>1000000000ull)return nil;
 return [crMenuIDs containsObject:canonical]?canonical:nil;
}
static NSString *crRowTitle(NSString *title,NSString *cid,NSString *explicitApp){
 NSString *canonical=crRowCID(cid,explicitApp);
 NSString *app=explicitApp?:crMenuApp;
 return canonical?crMenuText(title,app,canonical):title;
}

// ---- Loon bridge switch + launch gate (0.4.0/0.5.0 semantics unchanged) ----
static BOOL crSwitching;
static NSUInteger crGateGen;
static UIWindow *crAlertWindow;
static NSString *crLastRoute;       // last label confirmed switched
static uint64_t crLastRouteTime;
static NSString *crPendingRoute;    // observer/setActive 补切 waiting on gate
static void crAlert(NSString *message){
 dispatch_async(dispatch_get_main_queue(),^{
  @try{
   if(crAlertWindow){crAlertWindow.hidden=YES;crAlertWindow=nil;}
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
   dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(30*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
    if(crAlertWindow==window){window.hidden=YES;crAlertWindow=nil;}
   });
  }@catch(NSException *e){crAlertWindow=nil;}
 });
}
// One bridge request. completion runs on the main queue exactly once
// (watchdog in the caller covers a lost completion for the gate path).
static void crBridge(NSString *query,NSString *routeHeader,void (^completion)(NSDictionary *json,NSError *err,NSInteger status,NSString *bridgeError)){
 NSString *nonce=NSUUID.UUID.UUIDString;
 NSString *urlString=[NSString stringWithFormat:@"https://cr-switch.loon/?%@&nonce=%@",query,
  [nonce stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet]];
 NSMutableURLRequest *req=[NSMutableURLRequest requestWithURL:[NSURL URLWithString:urlString]
  cachePolicy:NSURLRequestReloadIgnoringLocalAndRemoteCacheData timeoutInterval:3];
 if(routeHeader)[req setValue:routeHeader forHTTPHeaderField:@"X-CR-Route"];
 [req setValue:nonce forHTTPHeaderField:@"X-CR-Nonce"];
 // 0.6.2: reuse one session so keep-alive/TLS resumption avoids a fresh
 // handshake to the MITM bridge on every launch.
 static NSURLSession *session;static dispatch_once_t once;
 dispatch_once(&once,^{
  NSURLSessionConfiguration *cfg=NSURLSessionConfiguration.ephemeralSessionConfiguration;
  cfg.timeoutIntervalForRequest=3;cfg.timeoutIntervalForResource=3;cfg.waitsForConnectivity=NO;
  cfg.HTTPMaximumConnectionsPerHost=2;
  session=[NSURLSession sessionWithConfiguration:cfg];
 });
 [[session dataTaskWithRequest:req completionHandler:^(NSData *data,NSURLResponse *resp,NSError *err){
  NSDictionary *json=nil;NSString *bridgeError=nil;
  if(!err&&data.length&&data.length<16384){
   id parsed=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
   if([parsed isKindOfClass:NSDictionary.class]&&[parsed[@"nonce"] isEqual:nonce]){
    if([parsed[@"ok"] isEqual:@YES])json=parsed;
    else if([parsed[@"error"] isKindOfClass:NSString.class]&&[parsed[@"error"] length])bridgeError=parsed[@"error"];
   }
  }
  NSInteger status=[resp isKindOfClass:NSHTTPURLResponse.class]?((NSHTTPURLResponse*)resp).statusCode:0;
  dispatch_async(dispatch_get_main_queue(),^{completion(json,err,status,bridgeError);});
 }] resume];
}
static void crSwitchOnly(NSString *label,NSString *why);
static void crDrainPending(void){
 if(crSwitching||!crPendingRoute)return;
 NSString *label=crPendingRoute;crPendingRoute=nil;
 if([label isEqual:crLastRoute]&&crTime()-crLastRouteTime<120000000000ull)return;
 crSwitchOnly(label,@"排队补切");
}
// Post-hoc safety net switch (observer / setActive). Never launches or
// blocks anything; failure alerts (throttled) because traffic may already
// be running on the wrong route.
static uint64_t crLastNetAlert;
static void crSwitchOnly(NSString *label,NSString *why){
 if(!crToken(label))return;
 if(crSwitching){crPendingRoute=[label copy];return;}
 crSwitching=YES;
 NSUInteger gen=++crGateGen;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(4.5*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
  if(crSwitching&&gen==crGateGen){crSwitching=NO;crGateGen++;crLog(@"补切看门狗超时 label=%@",label);crDrainPending();}
 });
 crLog(@"补切 route=%@ (%@)",label,why);
 NSString *q=[NSString stringWithFormat:@"route=%@&outlink=%d",
  [label stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet],
  crOutLinkSetting()?1:0];
 crBridge(q,label,^(NSDictionary *json,NSError *err,NSInteger status,NSString *berr){
  if(gen!=crGateGen)return;
  crSwitching=NO;crGateGen++;
  if(json){crLastRoute=[label copy];crLastRouteTime=crTime();crLog(@"补切成功 route=%@",label);}
  else{
   crLog(@"补切失败 route=%@ err=%@ status=%ld",label,err.localizedDescription?:@"-",(long)status);
   if(crTime()-crLastNetAlert>60000000000ull){crLastNetAlert=crTime();
    crAlert([NSString stringWithFormat:@"线路 %@ 补切未确认%@，容器可能已在错误线路上运行。请确认 Loon 正在运行。",label,berr?[NSString stringWithFormat:@"（%@）",berr]:@""]);}
  }
  crDrainPending();
 });
}
static void crGate(NSString *app,NSString *cid,void (^launch)(void));
static void crGateSwitch(NSString *app,NSString *cid,NSString *label,NSString *fbSetting,NSDictionary *fbGroups,void (^launch)(void));
static BOOL crHook(Class cls,SEL sel,BOOL isClass,const char *ret,const char *args,IMP hook,IMP *origOut);

// ---- 0.6.1: exit fallback (任务中心清理后回退) ----
// Setting (Preferences, default off): off / prev / a..h.
//  prev = each CR-* group the launch switch touched returns to ITS OWN
//         pre-switch selection (该规则组的默认状态), snapshotted via the
//         bridge ?plan= query before switching; not a unified CR-OUT value.
//  a..h = every touched group falls back to that one region.
// Trigger: the watched app's process exits AND the app switcher was
// visible at exit or within the previous 5s (or an SBApplication kill
// call for it was seen in that window). Backgrounding/lock/home keep the
// process alive, so they never trigger. A jetsam/system reclaim while the
// switcher is closed does not trigger. Residual ambiguity: a crash or
// jetsam exactly while the switcher is open looks identical to a user
// swipe-kill from SpringBoard's side; that case also falls back (logged).
static NSMutableDictionary *crWatch; // app -> {cid,label,setting,groups,seenRunning,start}
static BOOL crSwitcherVisible;
static uint64_t crSwitcherLastTime;
static NSMutableDictionary *crKillSeen; // app -> @{t,reason}
static BOOL crPolling;
static BOOL crAppRunning(NSString *app,BOOL *known){
 *known=NO;
 @try{
  Class ctrl=objc_lookUpClass("SBApplicationController");
  if(!ctrl||![ctrl respondsToSelector:sel_registerName("sharedInstance")])return NO;
  id instance=crCall0((id)ctrl,sel_registerName("sharedInstance"));
  SEL sel=sel_registerName("applicationWithBundleIdentifier:");
  if(!instance||![instance respondsToSelector:sel])return NO;
  id sbApp=crCall1(instance,sel,app);
  if(!sbApp){*known=YES;return NO;}
  SEL psSel=sel_registerName("processState");
  if([sbApp respondsToSelector:psSel]){
   id state=crCall0(sbApp,psSel);
   if(state&&[state respondsToSelector:sel_registerName("isRunning")]){
    *known=YES;
    return ((BOOL (*)(id,SEL))objc_msgSend)(state,sel_registerName("isRunning"));
   }
   if(state&&[state respondsToSelector:sel_registerName("pid")]){
    *known=YES;
    return ((int (*)(id,SEL))objc_msgSend)(state,sel_registerName("pid"))>0;
   }
  }
  if([sbApp respondsToSelector:sel_registerName("pid")]){
   *known=YES;
   return ((int (*)(id,SEL))objc_msgSend)(sbApp,sel_registerName("pid"))>0;
  }
 }@catch(NSException *e){}
 return NO;
}
static void crFallbackSwitch(NSString *app,NSDictionary *watch,int attempt){
 NSString *setting=watch[@"setting"];
 NSDictionary *groups=watch[@"groups"];
 NSString *query=nil;
 if([setting isEqual:@"prev"]){
  if(![groups isKindOfClass:NSDictionary.class]||!groups.count){
   crLog(@"回退跳过 app=%@：无启动前各组快照",app);return;
  }
  // Restore touched groups to the defaults table set in plugin
  // settings (bridge persistentStore), each group its own default.
  NSString *list=[[groups allKeys] componentsJoinedByString:@","];
  query=[NSString stringWithFormat:@"defaults=1&groups=%@",
   [list stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet]];
 }else{
  // Fixed region: restore every touched group to that region; without a
  // group list, fall back to switching CR-OUT only via the plain label.
  if([groups isKindOfClass:NSDictionary.class]&&groups.count){
   NSMutableDictionary *plan=[NSMutableDictionary dictionary];
   for(NSString *g in groups)plan[g]=setting;
   NSData *data=[NSJSONSerialization dataWithJSONObject:plan options:0 error:nil];
   NSString *json=[[NSString alloc]initWithData:data encoding:NSUTF8StringEncoding];
   query=[NSString stringWithFormat:@"restore=%@&region=1",
    [json stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet]];
  }else query=[NSString stringWithFormat:@"route=%@",setting];
 }
 if(crSwitching){
  if(attempt<5){dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(2*NSEC_PER_SEC)),dispatch_get_main_queue(),^{crFallbackSwitch(app,watch,attempt+1);});}
  else crLog(@"回退放弃 app=%@：切换通道持续占用",app);
  return;
 }
 crSwitching=YES;
 NSUInteger gen=++crGateGen;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(4.5*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
  if(crSwitching&&gen==crGateGen){crSwitching=NO;crGateGen++;crLog(@"回退看门狗超时 app=%@",app);crDrainPending();}
 });
 crLog(@"退出回退 app=%@ setting=%@ groups=%@",app,setting,groups?:@{});
 crBridge(query,nil,^(NSDictionary *json,NSError *err,NSInteger status,NSString *berr){
  if(gen!=crGateGen)return;
  crSwitching=NO;crGateGen++;
  if(json){crLastRoute=nil;crLog(@"退出回退成功 app=%@ selected=%@",app,json[@"selected"]?:@"-");}
  else crLog(@"退出回退失败 app=%@ err=%@ status=%ld（仅日志，不弹窗）",app,err.localizedDescription?:@"-",(long)status);
  crDrainPending();
 });
}
static void crPollWatch(void){
 if(!crWatch.count){crPolling=NO;return;}
 uint64_t now=crTime();
 for(NSString *app in [crWatch allKeys]){
  NSMutableDictionary *watch=crWatch[app];
  BOOL known=NO;BOOL running=crAppRunning(app,&known);
  if(!known){
   if(now-[watch[@"start"] unsignedLongLongValue]>120000000000ull){
    crLog(@"回退监听放弃 app=%@：无法查询进程状态",app);[crWatch removeObjectForKey:app];
   }
   continue;
  }
  if(running){watch[@"seenRunning"]=@YES;continue;}
  uint64_t age=now-[watch[@"start"] unsignedLongLongValue];
  if(![watch[@"seenRunning"] boolValue]&&age<30000000000ull)continue; // still launching
  [crWatch removeObjectForKey:app];
  BOOL switcherRecent=crSwitcherVisible||(crSwitcherLastTime&&now-crSwitcherLastTime<5000000000ull);
  NSDictionary *kill=crKillSeen[app];
  BOOL killRecent=kill&&(now-[kill[@"t"] unsignedLongLongValue]<5000000000ull);
  if(switcherRecent||killRecent){
   crLog(@"检测到任务中心清理 app=%@ switcher=%d kill=%@ reason=%@",app,switcherRecent,kill?@"yes":@"no",kill[@"reason"]?:@"-");
   crFallbackSwitch(app,watch,0);
  }else{
   crLog(@"进程退出但非任务中心清理（系统回收/崩溃），不回退 app=%@",app);
  }
 }
 if(crWatch.count)dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(1*NSEC_PER_SEC)),dispatch_get_main_queue(),^{crPollWatch();});
 else crPolling=NO;
}
static void crRegisterWatch(NSString *app,NSString *cid,NSString *label,NSString *setting,NSDictionary *groups){
 if(!crWatch)crWatch=[NSMutableDictionary dictionary];
 crWatch[app]=[NSMutableDictionary dictionaryWithDictionary:
  @{@"cid":cid?:@"",@"label":label?:@"",@"setting":setting,
    @"groups":groups?:@{},@"seenRunning":@NO,@"start":@(crTime())}];
 crLog(@"回退监听登记 app=%@ cid=%@ label=%@ setting=%@ groups=%lu",app,cid,label,setting,(unsigned long)[groups count]);
 if(!crPolling){crPolling=YES;dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(1*NSEC_PER_SEC)),dispatch_get_main_queue(),^{crPollWatch();});}
}
// Switcher visibility + SBApplication kill calls (diagnostic + trigger aid).
typedef void (*CRViewAppear)(id,SEL,BOOL);
static CRViewAppear crOrigSwitcherWillAppear,crOrigSwitcherDidDisappear;
static void crSwitcherWillAppear(id self,SEL cmd,BOOL animated){
 crSwitcherVisible=YES;crSwitcherLastTime=crTime();
 if(crOrigSwitcherWillAppear)crOrigSwitcherWillAppear(self,cmd,animated);
}
static void crSwitcherDidDisappear(id self,SEL cmd,BOOL animated){
 crSwitcherVisible=NO;crSwitcherLastTime=crTime();
 if(crOrigSwitcherDidDisappear)crOrigSwitcherDidDisappear(self,cmd,animated);
}
typedef void (*CRKill)(id,SEL,long long,BOOL,id);
static CRKill crOrigKill;
static void crKillHook(id self,SEL cmd,long long reason,BOOL report,id desc){
 @try{
  SEL bid=sel_registerName("bundleIdentifier");
  if([self respondsToSelector:bid]){
   id app=crCall0(self,bid);
   if(crApp(app)){
    if(!crKillSeen)crKillSeen=[NSMutableDictionary dictionary];
    crKillSeen[app]=@{@"t":@(crTime()),@"reason":@(reason)};
    crLog(@"SBApplication kill app=%@ reason=%lld report=%d switcher=%d",app,reason,report,crSwitcherVisible);
   }
  }
 }@catch(NSException *e){}
 if(crOrigKill)crOrigKill(self,cmd,reason,report,desc);
}
static BOOL crBoundFallback;
static void crBindFallback(void){
 if(crBoundFallback)return;
 BOOL any=NO;
 for(NSString *name in @[@"SBFluidSwitcherViewController",@"SBAppSwitcherViewController",@"SBFluidSwitcherWindowSceneViewController"]){
  Class cls=objc_lookUpClass(name.UTF8String);
  if(!cls)continue;
  IMP orig=NULL;
  if(!crOrigSwitcherWillAppear&&crHook(cls,@selector(viewWillAppear:),NO,"v","B",(IMP)crSwitcherWillAppear,&orig)){
   crOrigSwitcherWillAppear=(CRViewAppear)orig;any=YES;crLog(@"回退监听：任务中心 %@ viewWillAppear 已绑定",name);
  }
  orig=NULL;
  if(!crOrigSwitcherDidDisappear&&crHook(cls,@selector(viewDidDisappear:),NO,"v","B",(IMP)crSwitcherDidDisappear,&orig)){
   crOrigSwitcherDidDisappear=(CRViewAppear)orig;any=YES;
  }
  if(crOrigSwitcherWillAppear)break;
 }
 Class sbApp=objc_lookUpClass("SBApplication");
 if(sbApp){
  for(NSString *selName in @[@"killWithReason:andReport:withDescription:",@"_terminateWithReason:andReport:withDescription:"]){
   IMP orig=NULL;
   if(crHook(sbApp,sel_registerName(selName.UTF8String),NO,"v","qB@",(IMP)crKillHook,&orig)){
    crOrigKill=(CRKill)orig;any=YES;crLog(@"回退监听：SBApplication %@ 已绑定",selName);break;
   }
  }
 }
 crBoundFallback=any;
 crLog(@"feature exit-fallback %@ switcher=%d kill=%d",any?@"已绑定":@"降级（无任务中心/kill 入口）",
  crOrigSwitcherWillAppear!=NULL,crOrigKill!=NULL);
}

// 0.6.1: unbound containers follow each rule group's OWN default state
// (bridge-maintained defaults table, ?defaults=1), not CR-OUT's current
// selection and no unified letter is written as a binding. The bridge
// restores every CR-* group to its recorded default (first call records
// the current selections as the defaults). Failure is fail-closed.
static void crFollowDefaults(NSString *app,NSString *cid,void (^launch)(void)){
 if(crSwitching){crLog(@"切换进行中，拦截重复点击");crAlert(@"正在切换线路，请稍候再点。");return;}
 crSwitching=YES;
 NSUInteger gen=++crGateGen;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(4.5*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
  if(crSwitching&&gen==crGateGen){
   crSwitching=NO;crGateGen++;
   crLog(@"各组默认恢复看门狗超时，复位闸门，阻止启动");
   crAlert(@"恢复各规则组默认状态超时，未绑定容器未启动。请确认 Loon 正在运行后重试，或在设置里手动绑定线路。");
   crDrainPending();
  }
 });
 crLog(@"未绑定容器跟随各规则组默认状态 app=%@ cid=%@",app,cid);
 crBridge(@"defaults=1",nil,^(NSDictionary *json,NSError *err,NSInteger status,NSString *berr){
  if(gen!=crGateGen)return;
  crSwitching=NO;crGateGen++;
  if(!json){
   crLog(@"各组默认恢复失败 err=%@ status=%ld，阻止启动",err.localizedDescription?:@"-",(long)status);
   crAlert([NSString stringWithFormat:@"无法恢复各规则组默认状态%@，未绑定容器未启动。请确认 Loon 正在运行且 CR-Bridge 脚本已更新，或在设置里手动绑定线路。",berr?[NSString stringWithFormat:@"（%@）",berr]:@""]);
   crDrainPending();return;
  }
  crLog(@"未绑定容器已跟随各组默认 groups=%@",json[@"groups"]?:@{});
  crLastRoute=nil;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.05*NSEC_PER_SEC)),dispatch_get_main_queue(),^{launch();});
  crDrainPending();
 });
}
static void crGate(NSString *app,NSString *cid,void (^launch)(void)){
 NSString *label=nil;CRState state=crLookup(app,cid,&label);
 crLog(@"点击容器 app=%@ cid=%@ 绑定状态=%d label=%@",app,cid,(int)state,label?:@"-");
 if(state==CRUnset){crFollowDefaults(app,cid,launch);return;}
 if(state!=CRPaired||!label){crLog(@"绑定不可读，阻止启动");crAlert(@"容器线路绑定不可读，未启动容器。");return;}
 if(crSwitching){crLog(@"切换进行中，拦截重复点击");crAlert(@"正在切换线路，请稍候再点。");return;}
 NSString *fbSetting=crFallbackSetting();
 // 0.6.2: no separate ?plan round trip; bridge returns pre-switch
 // group snapshot in the route receipt itself.
 crGateSwitch(app,cid,label,fbSetting,nil,launch);
}
static void crGateSwitch(NSString *app,NSString *cid,NSString *label,NSString *fbSetting,NSDictionary *fbGroups,void (^launch)(void)){
 if(crSwitching){crLog(@"切换进行中，拦截重复点击");crAlert(@"正在切换线路，请稍候再点。");return;}
 crSwitching=YES;
 NSUInteger gen=++crGateGen;
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(4.5*NSEC_PER_SEC)),dispatch_get_main_queue(),^{
  if(crSwitching&&gen==crGateGen){
   crSwitching=NO;crGateGen++;
   crLog(@"桥接看门狗超时，复位闸门，阻止启动");
   crAlert(@"线路切换超时，未启动容器。");
   crDrainPending();
  }
 });
 crLog(@"桥接请求 route=%@",label);
 NSString *q=[NSString stringWithFormat:@"route=%@&outlink=%d",
  [label stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet],
  crOutLinkSetting()?1:0];
 crBridge(q,label,^(NSDictionary *json,NSError *err,NSInteger status,NSString *berr){
  if(gen!=crGateGen)return;
  crSwitching=NO;crGateGen++;
  BOOL ok=json!=nil;
  crLog(@"桥接结果 ok=%d err=%@ status=%ld berr=%@，%@",ok,err.localizedDescription?:@"-",(long)status,berr?:@"-",ok?@"放行启动":@"阻止启动");
  if(ok){
   crLastRoute=[label copy];crLastRouteTime=crTime();crPendingRoute=nil;
   if(![fbSetting isEqual:@"off"])crRegisterWatch(app,cid,label,fbSetting,fbGroups?:([json[@"groups"] isKindOfClass:NSDictionary.class]?json[@"groups"]:nil));
   dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(0.05*NSEC_PER_SEC)),dispatch_get_main_queue(),^{launch();});
  }else crAlert([NSString stringWithFormat:@"线路 %@ 切换未确认%@，未启动容器。",label,berr?[NSString stringWithFormat:@"（%@）",berr]:berr?:@"（Loon 未响应或回执不符）"]);
  crDrainPending();
 });
}
static id crWrapHandler(id handler,NSString *cid,NSString *explicitApp){
 NSString *canonical=crRowCID(cid,explicitApp);
 if(!canonical||!handler)return handler;
 NSString *app=[(explicitApp?:crMenuApp) copy];
 // 0.6.2 prewarm: menu is on screen, user tap is imminent; warm the
 // bridge TLS/keep-alive now (throttled 20s) so the gate request reuses it.
 static uint64_t crWarmTime;
 if(crTime()-crWarmTime>20000000000ull){crWarmTime=crTime();crBridge(@"current=1",nil,^(NSDictionary *j,NSError *e,NSInteger st,NSString *be){});}
 crLog(@"包装菜单 handler app=%@ cid=%@",app,canonical);
 void (^orig)(id)=[handler copy];
 return [^(id action){crGate(app,canonical,^{orig(action);});} copy];
}

// ---- Block capture feature scan (ask-on-launch picker / create) ----
// A block's captures start at word 4; the descriptor (word 3) carries the
// total block size, which bounds the scan. A candidate word is only
// treated as an object when it is a plausible heap pointer whose class is
// a registered ObjC class; scalars/doubles/C pointers fail that check.
// This replaces the fixed capture offsets (+0x20/+0x30 etc.) of 0.5.0,
// which remain as an exact-mode fast path.
static NSSet *crClassSet;
static void crRefreshClassSet(void){
 @try{
  unsigned int count=0;Class *list=objc_copyClassList(&count);
  if(!list)return;
  NSMutableSet *s=[NSMutableSet setWithCapacity:count];
  for(unsigned int i=0;i<count;i++)[s addObject:@((uintptr_t)list[i])];
  free(list);
  crClassSet=s;
 }@catch(NSException *e){}
}
static id crCandidateObject(uintptr_t word){
 uintptr_t ptr=word&0x00007fffffffffffULL;
 if(ptr!=word||ptr<0x100000000ULL||(ptr&7))return nil;
 Class cls=object_getClass((__bridge id)(void *)ptr);
 if(!cls||![crClassSet containsObject:@((uintptr_t)cls)])return nil;
 return (__bridge id)(void *)ptr;
}
static NSArray<NSNumber *> *crBlockCaptures(id handler,uintptr_t *invokeOut){
 if(!handler)return nil;
 uintptr_t *words=(uintptr_t *)(__bridge void *)handler;
 uintptr_t invoke=words[2]&0x00007fffffffffffULL;
 if(invokeOut)*invokeOut=invoke;
 uintptr_t desc=words[3]&0x00007fffffffffffULL;
 if(desc<0x100000000ULL||(desc&7))return nil;
 uintptr_t size=((uintptr_t *)desc)[1];
 if(size<40||size>8192||(size&7))return nil;
 NSMutableArray *out=[NSMutableArray array];
 for(uintptr_t i=4;i<size/8;i++)[out addObject:@(words[i])];
 return out;
}
static char crRouteFieldKey,crRoutePickerKey;
static NSString *crPendingApp,*crPendingLabel;
static uint64_t crPendingTime;
// Picker: captures contain a (containerID, applicationID) string pair that
// the official API confirms belongs together. Nothing else in CraneSB
// builds a UIAlertAction with such a pair.
static BOOL crScanPicker(id handler,NSString **appOut,NSString **cidOut){
 NSArray *caps=crBlockCaptures(handler,NULL);
 if(!caps)return NO;
 NSMutableArray *cids=[NSMutableArray array],*apps=[NSMutableArray array];
 for(NSNumber *n in caps){
  id obj=crCandidateObject(n.unsignedLongLongValue);
  if(![obj isKindOfClass:NSString.class])continue;
  NSString *cid=crCID(obj);if(cid&&![cids containsObject:cid])[cids addObject:cid];
  if(crApp(obj)&&![apps containsObject:obj])[apps addObject:obj];
 }
 for(NSString *app in apps)for(NSString *cid in cids)
  if(crIsContainer(app,cid)){*appOut=app;*cidOut=cid;return YES;}
 return NO;
}
// Create: captures contain our route-field alert plus an item exposing
// applicationID. The associated route field makes this unambiguous.
static BOOL crScanCreate(id handler,NSString **appOut){
 NSArray *caps=crBlockCaptures(handler,NULL);
 if(!caps)return NO;
 BOOL haveAlert=NO;NSString *app=nil;
 for(NSNumber *n in caps){
  id obj=crCandidateObject(n.unsignedLongLongValue);
  if(!obj)continue;
  if([obj isKindOfClass:UIAlertController.class]&&objc_getAssociatedObject(obj,&crRouteFieldKey))haveAlert=YES;
  else if(!app&&[obj respondsToSelector:sel_registerName("applicationID")]){
   id value=crCall0(obj,sel_registerName("applicationID"));
   if(crApp(value))app=value;
  }
 }
 if(haveAlert&&app){*appOut=app;return YES;}
 return NO;
}
typedef id (*CRAlertMaker)(id,SEL,id,NSInteger,id);
static CRAlertMaker crOrigAlert;
static id crAlertAction(id self,SEL cmd,NSString *title,NSInteger style,id handler){
 uintptr_t caller=crCaller();
 if(handler&&(crFromCrane(caller)||caller==crPickerPC||caller==crCreateActionPC))@try{
  uintptr_t invoke=0;NSArray *caps=crBlockCaptures(handler,&invoke);
  if(!caps&&crExactMode&&(caller==crPickerPC||caller==crCreateActionPC)){
   uintptr_t *words=(uintptr_t *)(__bridge void *)handler;
   caps=@[@(words[4]),@(words[5]),@(words[6])];
  }
  BOOL invokeCrane=crFromCrane(invoke);
  // Exact fast path (known UUID): fixed capture layout, 0.5.0 semantics.
  if(crExactMode&&caller==crCreateActionPC&&invoke==crCreateBlockPC&&caps.count>=2){
   id alert=crCandidateObject([caps[0] unsignedLongLongValue]);
   id item=crCandidateObject([caps[1] unsignedLongLongValue]);
   UITextField *routeField=[alert isKindOfClass:UIAlertController.class]?objc_getAssociatedObject(alert,&crRouteFieldKey):nil;
   if(routeField&&[item respondsToSelector:sel_registerName("applicationID")]){
    void (^orig)(id)=[handler copy];
    handler=[^(id action){
     @try{
      NSString *app=crCall0(item,sel_registerName("applicationID"));
      NSString *label=crLabelFromText(routeField.text);
      crPendingApp=crApp(app)?[app copy]:nil;
      crPendingLabel=crPendingApp?label:nil;
      crPendingTime=crTime();
      crLog(@"新增容器创建点击 app=%@ label=%@ (exact)",app,label?:@"不绑定");
     }@catch(NSException *e){crPendingApp=nil;crPendingLabel=nil;}
     orig(action);
    } copy];
    return crOrigAlert(self,cmd,title,style,handler);
   }
  }
  if(crExactMode&&caller==crPickerPC&&invoke==crPickerBlockPC&&caps.count>=3){
   id cidObj=crCandidateObject([caps[0] unsignedLongLongValue]);
   id appObj=crCandidateObject([caps[2] unsignedLongLongValue]);
   NSString *canonical=crCID(cidObj);
   if(canonical&&crApp(appObj)){
    title=crMenuText(title,appObj,canonical);
    void (^orig)(id)=[handler copy];
    NSString *appCopy=[appObj copy];
    handler=[^(id action){crGate(appCopy,canonical,^{orig(action);});} copy];
    crLog(@"包装启动选择菜单 handler app=%@ cid=%@ (exact)",appCopy,canonical);
    return crOrigAlert(self,cmd,title,style,handler);
   }
  }
  // Feature path: block defined in CraneSB (or called from it) plus
  // capture semantics validated against the official API.
  if(invokeCrane||crFromCrane(caller)){
   NSString *app=nil;
   if(crScanCreate(handler,&app)){
    // Recover the route field from the captured alert for label reading.
    UITextField *routeField=nil;
    for(NSNumber *n in caps){
     id obj=crCandidateObject(n.unsignedLongLongValue);
     if([obj isKindOfClass:UIAlertController.class]){
      routeField=objc_getAssociatedObject(obj,&crRouteFieldKey);
      if(routeField)break;
     }
    }
    if(routeField){
     void (^orig)(id)=[handler copy];
     NSString *appCopy=[app copy];
     handler=[^(id action){
      @try{
       NSString *label=crLabelFromText(routeField.text);
       crPendingApp=[appCopy copy];
       crPendingLabel=label;
       crPendingTime=crTime();
       crLog(@"新增容器创建点击 app=%@ label=%@ (feature)",appCopy,label?:@"不绑定");
      }@catch(NSException *e){crPendingApp=nil;crPendingLabel=nil;}
      orig(action);
     } copy];
     return crOrigAlert(self,cmd,title,style,handler);
    }
   }
   NSString *cid=nil;app=nil;
   if(crScanPicker(handler,&app,&cid)){
    title=crMenuText(title,app,cid);
    void (^orig)(id)=[handler copy];
    NSString *appCopy=[app copy],*cidCopy=[cid copy];
    handler=[^(id action){crGate(appCopy,cidCopy,^{orig(action);});} copy];
    crLog(@"包装启动选择菜单 handler app=%@ cid=%@ (feature)",appCopy,cidCopy);
    return crOrigAlert(self,cmd,title,style,handler);
   }
  }
 }@catch(NSException *e){}
 return crOrigAlert(self,cmd,title,style,handler);
}
// New-container route picker field. Feature match: called from CraneSB,
// alert has exactly one existing text field, empty and not secure (a name
// field; rename fields are prefilled, passcode fields are secure). If
// CRNewContainerAlert is a UIAlertController subclass in this Crane
// version, require it; exact mode trusts the known call site instead.
typedef void (*CRAddField)(id,SEL,id);
static CRAddField crOrigAddField;
static void crAddFieldHook(id self,SEL cmd,id handler){
 uintptr_t caller=crCaller();
 crOrigAddField(self,cmd,handler);
 if(caller!=crAddFieldPC&&!crFromCrane(caller))return;
 @try{
  UIAlertController *alert=(UIAlertController *)self;
  if(alert.textFields.count!=1)return;
  if(objc_getAssociatedObject(alert,&crRouteFieldKey))return;
  UITextField *first=alert.textFields.firstObject;
  if(first.secureTextEntry||first.text.length)return;
  if(caller!=crAddFieldPC){
   Class known=objc_lookUpClass("CRNewContainerAlert");
   if(known&&[known isSubclassOfClass:UIAlertController.class]&&![alert isKindOfClass:known])return;
  }
  __block UITextField *routeField=nil;
  __block CRRoutePicker *picker=nil;
  crOrigAddField(self,cmd,^(UITextField *tf){
   routeField=tf;tf.placeholder=@"代理策略（点选）";
   picker=crAttachRoutePicker(tf,nil);
  });
  objc_setAssociatedObject(alert,&crRouteFieldKey,routeField,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  objc_setAssociatedObject(alert,&crRoutePickerKey,picker,OBJC_ASSOCIATION_RETAIN_NONATOMIC);
  crLog(@"新增容器弹窗已加入代理策略选择 (%@)",caller==crAddFieldPC?@"exact":@"feature");
 }@catch(NSException *e){crLog(@"新增容器弹窗加策略选择失败 %@",e.reason);}
}
// Official API: createNewContainerWithName:forApplicationWithIdentifier:
// returns the new container ID in every documented libCrane version.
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
// Official API: applicationSettingsForApplicationWithIdentifier: supplies
// the fresh menu context (app + container IDs) for UIAction rows, which
// carry no application argument of their own.
static id crObserve(id self,SEL sel,NSString *app){
 id result=crOrigSettings(self,sel,app);
 if(!NSThread.isMainThread||!crApp(app))return result;
 @try{
  NSSet *ids=crIDsFromSettings(result);
  if(ids){crMenuApp=[app copy];crMenuIDs=ids;crSeenTime=crTime();}
 }@catch(NSException *e){}
 return result;
}
typedef id (*CRActionMaker)(id,SEL,id,id,id,id);
typedef id (*CRBadgeMaker)(id,SEL,id,id,id,id,id,id);
static CRActionMaker crOrigAction;
static CRBadgeMaker crOrigBadge;
static id crAction(id self,SEL cmd,NSString *title,id image,NSString *identifier,id handler){
 uintptr_t caller=crCaller();
 // UIAction is system-wide: only CraneSB call sites are candidates, and
 // only when the identifier is a container of the fresh-context app.
 if(caller==crActionPC||crFromCrane(caller))@try{
  NSString *canonical=crRowCID(identifier,nil);
  if(canonical){title=crMenuText(title,crMenuApp,canonical);handler=crWrapHandler(handler,identifier,nil);}
 }@catch(NSException *e){}
 return crOrigAction(self,cmd,title,image,identifier,handler);
}
static id crBadge(id self,SEL cmd,NSString *title,id badge,id image,NSString *identifier,NSString *app,id handler){
 // CRBadgeAction is Crane's own class: the factory itself is the signal.
 // Wrap only when (app, identifier) is a verified container pair.
 @try{
  NSString *canonical=crRowCID(identifier,app);
  if(canonical){title=crMenuText(title,app,canonical);handler=crWrapHandler(handler,identifier,app);}
 }@catch(NSException *e){}
 return crOrigBadge(self,cmd,title,badge,image,identifier,app,handler);
}
// ---- Post-hoc safety net: official setActive + CraneManagerObserver ----
// Any path that activates a container without going through the gate
// (Activator, shortcuts, future Crane UI, a feature-match miss) still gets
// its route switched after the fact. This cannot un-launch the app or
// recall traffic already sent on the old route; it only fixes what
// follows. Unbound containers are left alone here (auto-bind stays a
// launch-gate decision, not a settings-change side effect).
static uint64_t crNetReadyTime;
static NSMutableDictionary *crActiveCache;
static void crNoteActive(NSString *app,NSString *cid,NSString *source){
 if(!crApp(app)||!crCID(cid))return;
 dispatch_async(dispatch_get_main_queue(),^{
  @try{
   if(!crActiveCache)crActiveCache=[NSMutableDictionary dictionary];
   NSString *prev=crActiveCache[app];
   crActiveCache[app]=[cid copy];
   if([prev isEqual:cid])return;
   if(crTime()<crNetReadyTime){crLog(@"补切抑制（绑定后宽限期）app=%@ cid=%@ (%@)",app,cid,source);return;}
   NSString *label=nil;CRState st=crLookup(app,cid,&label);
   if(st!=CRPaired||!label)return;
   if([label isEqual:crLastRoute]&&crTime()-crLastRouteTime<120000000000ull)return;
   crLog(@"检测到容器激活 app=%@ cid=%@ label=%@ (%@)",app,cid,label,source);
   crSwitchOnly(label,source);
  }@catch(NSException *e){}
 });
}
typedef void (*CRSetActive)(id,SEL,id,id);
typedef void (*CRSetActiveBio)(id,SEL,id,id,id);
static CRSetActive crOrigSetActive;
static CRSetActiveBio crOrigSetActiveBio;
static void crSetActiveHook(id self,SEL cmd,NSString *cid,NSString *app){
 crOrigSetActive(self,cmd,cid,app);
 crNoteActive(app,cid,@"setActive");
}
static void crSetActiveBioHook(id self,SEL cmd,NSString *cid,NSString *app,void (^handler)(BOOL)){
 void (^wrapped)(BOOL)=handler?^(BOOL ok){if(ok)crNoteActive(app,cid,@"setActiveBio");handler(ok);}:nil;
 crOrigSetActiveBio(self,cmd,cid,app,wrapped);
}
@interface CRRouteObserver : NSObject
@end
@implementation CRRouteObserver
- (void)didChangeSettingsForApplicationWithIdentifier:(NSString *)app{
 @try{
  SEL sel=sel_registerName("activeContainerIdentifierForApplicationWithIdentifier:");
  if(crMgr&&[crMgr respondsToSelector:sel]){
   id cid=crCall1(crMgr,sel,app);
   if([cid isKindOfClass:NSString.class])crNoteActive(app,cid,@"observer");
  }
 }@catch(NSException *e){}
}
- (void)didChangeContainersOfApplicationWithIdentifier:(NSString *)app{
 if(crMemberCache&&app)crMemberCache[app]=nil;
}
@end
static CRRouteObserver *crObserver;

// ---- Per-feature binding: each feature binds or degrades on its own ----
static BOOL crBoundSettings,crBoundBadge,crBoundAction,crBoundAlert,crBoundField,crBoundCreate,crBoundNet;
static BOOL crFailedSettings,crFailedBadge,crFailedAction,crFailedAlert,crFailedField,crFailedCreate,crFailedNet;
static const struct mach_header *crFindImage(const char *suffix){
 size_t n=strlen(suffix);
 for(uint32_t i=0;i<_dyld_image_count();i++){
  const char *p=_dyld_get_image_name(i);
  if(p&&strlen(p)>=n&&!strcmp(p+strlen(p)-n,suffix))return _dyld_get_image_header(i);
 }
 return NULL;
}
static BOOL crHook(Class cls,SEL sel,BOOL isClass,const char *ret,const char *args,IMP hook,IMP *origOut){
 Method m=isClass?class_getClassMethod(cls,sel):class_getInstanceMethod(cls,sel);
 if(!crSig(m,ret,args))return NO;
 IMP imp=method_getImplementation(m);
 if(!imp||imp==hook)return NO;
 *origOut=imp;
 method_setImplementation(m,hook);
 return YES;
}
#ifndef CR_LAB
static void crMenuBind(void){
 if(!NSThread.isMainThread)return;
 crBindFallback();
 if(crBoundSettings&&crBoundBadge&&crBoundAction&&crBoundAlert&&crBoundField&&crBoundCreate&&crBoundNet)return;
 Class badge=objc_lookUpClass("CRBadgeAction"),mgr=objc_lookUpClass("CraneManager");
 const struct mach_header *sb=crFindImage("/CraneSB.dylib");
 if(sb&&!crSBBase){
  uintptr_t base=0,end=0;
  if(crImageRange(sb,&base,&end)){crSBBase=base;crSBEnd=end;}
  crExactMode=crExact(sb,@"876E1F28-97D7-300C-9287-EFEF45CD9B88",@"D37F5643-0736-3D40-8DC9-E7DBD7F13C15");
  if(crExactMode){
   BOOL pac=(sb->cpusubtype&0xff)==2;
   crCapturePC=crSBBase+(pac?0xf93c:0xeaf4);
   crActionPC=crSBBase+(pac?0xfc50:0xedbc);
   crBadgePC=crSBBase+(pac?0xfc18:0xed84);
   crPickerPC=crSBBase+(pac?0xeec0:0xe14c);
   crPickerBlockPC=crSBBase+(pac?0xf108:0xe394);
   crAddFieldPC=crSBBase+(pac?0x637c:0x605c);
   crCreateActionPC=crSBBase+(pac?0x6418:0x60e0);
   crCreateBlockPC=crSBBase+(pac?0x6570:0x6208);
  }
  crLog(@"CraneSB 已定位 mode=%@ range=%p-%p",crExactMode?@"exact+feature":@"feature",(void *)crSBBase,(void *)crSBEnd);
 }
 if(mgr&&!crMgr)@try{
  Method shared=class_getClassMethod(mgr,sel_registerName("sharedManager"));
  if(crSig(shared,"@",NULL))crMgr=crCall0((id)mgr,sel_registerName("sharedManager"));
 }@catch(NSException *e){}
 // Settings context (official API).
 if(mgr&&!crBoundSettings&&!crFailedSettings){
  IMP orig=NULL;
  if(crHook(mgr,sel_registerName("applicationSettingsForApplicationWithIdentifier:"),NO,"@","@",(IMP)crObserve,&orig)){
   crOrigSettings=(CRSettingsGetter)orig;crBoundSettings=YES;crLog(@"feature settings-context 已绑定");
  }else{crFailedSettings=YES;crLog(@"feature settings-context 降级：方法签名不符");}
 }
 // Long-press menu badge rows (Crane's own class).
 if(badge&&!crBoundBadge&&!crFailedBadge){
  IMP orig=NULL;
  if(crHook(badge,sel_registerName("actionWithTitle:badgeText:image:identifier:associatedApplicationIdentifier:handler:"),YES,"@","@@@@@?",(IMP)crBadge,&orig)){
   crOrigBadge=(CRBadgeMaker)orig;crBoundBadge=YES;crLog(@"feature menu-badge 已绑定");
  }else{crFailedBadge=YES;crLog(@"feature menu-badge 降级：类/签名不符");}
 }
 // System-wide factories: only bind once the CraneSB range is known, so
 // caller discrimination is always available. Absent image = retry later,
 // not a permanent failure.
 if(crSBBase&&!crBoundAction&&!crFailedAction){
  IMP orig=NULL;
  if(crHook(UIAction.class,@selector(actionWithTitle:image:identifier:handler:),YES,"@","@@@?",(IMP)crAction,&orig)){
   crOrigAction=(CRActionMaker)orig;crBoundAction=YES;crLog(@"feature menu-action 已绑定");
  }else{crFailedAction=YES;crLog(@"feature menu-action 降级：签名不符");}
 }
 if(crSBBase&&!crBoundAlert&&!crFailedAlert){
  IMP orig=NULL;
  if(crHook(UIAlertAction.class,@selector(actionWithTitle:style:handler:),YES,"@","@q?",(IMP)crAlertAction,&orig)){
   crOrigAlert=(CRAlertMaker)orig;crBoundAlert=YES;crRefreshClassSet();crLog(@"feature picker/create-alert 已绑定");
  }else{crFailedAlert=YES;crLog(@"feature picker/create-alert 降级：签名不符");}
 }
 if(crSBBase&&!crBoundField&&!crFailedField){
  IMP orig=NULL;
  if(crHook(UIAlertController.class,@selector(addTextFieldWithConfigurationHandler:),NO,"v","?",(IMP)crAddFieldHook,&orig)){
   crOrigAddField=(CRAddField)orig;crBoundField=YES;crLog(@"feature new-container-field 已绑定");
  }else{crFailedField=YES;crLog(@"feature new-container-field 降级：签名不符");}
 }
 if(mgr&&!crBoundCreate&&!crFailedCreate){
  IMP orig=NULL;
  if(crHook(mgr,sel_registerName("createNewContainerWithName:forApplicationWithIdentifier:"),NO,"@","@@",(IMP)crCreateHook,&orig)){
   crOrigCreate=(CRCreateContainer)orig;crBoundCreate=YES;crLog(@"feature create-bind 已绑定");
  }else{crFailedCreate=YES;crLog(@"feature create-bind 降级：签名不符");}
 }
 // Safety net: setActive hooks + observer (official API). Bound as one
 // feature; either half alone still helps, so partial success counts.
 if(mgr&&crMgr&&!crBoundNet&&!crFailedNet){
  BOOL any=NO;IMP orig=NULL;
  if(crHook(mgr,sel_registerName("setActiveContainerIdentifier:forApplicationWithIdentifier:"),NO,"v","@@",(IMP)crSetActiveHook,&orig)){
   crOrigSetActive=(CRSetActive)orig;any=YES;
  }
  orig=NULL;
  if(crHook(mgr,sel_registerName("setActiveContainerIdentifier:forApplicationWithIdentifier:usingBiometricsIfNeededWithSuccessHandler:"),NO,"v","@@?",(IMP)crSetActiveBioHook,&orig)){
   crOrigSetActiveBio=(CRSetActiveBio)orig;any=YES;
  }
  @try{
   SEL add=sel_registerName("addObserver:");
   Method m=class_getInstanceMethod(mgr,add);
   if(crSig(m,"v","@")){
    if(!crObserver)crObserver=[CRRouteObserver new];
    (void)crCall1(crMgr,add,crObserver);
    any=YES;
   }
  }@catch(NSException *e){}
  if(any){
   crBoundNet=YES;
   // Grace period: activations replayed during SpringBoard startup must
   // not hijack CR-OUT; the launch gate covers real launches meanwhile.
   crNetReadyTime=crTime()+15000000000ull;
   // Seed the active cache without switching anything.
   @try{
    SEL appsSel=sel_registerName("identfiersOfApplicationsThatHaveNonDefaultContainers");
    if(![crMgr respondsToSelector:appsSel])appsSel=sel_registerName("identifiersOfApplicationsThatHaveNonDefaultContainers");
    SEL activeSel=sel_registerName("activeContainerIdentifierForApplicationWithIdentifier:");
    if([crMgr respondsToSelector:appsSel]&&[crMgr respondsToSelector:activeSel]){
     id apps=crCall0(crMgr,appsSel);
     if([apps isKindOfClass:NSArray.class]){
      if(!crActiveCache)crActiveCache=[NSMutableDictionary dictionary];
      for(id app in apps){
       if(!crApp(app))continue;
       id cid=crCall1(crMgr,activeSel,app);
       if(crCID(cid))crActiveCache[app]=cid;
      }
     }
    }
   }@catch(NSException *e){}
   crLog(@"feature safety-net 已绑定 setActive=%d bio=%d observer=%d",crOrigSetActive!=NULL,crOrigSetActiveBio!=NULL,crObserver!=nil);
  }else{crFailedNet=YES;crLog(@"feature safety-net 降级：官方 API 不可用");}
 }
}
static void crMenuImage(const struct mach_header *h,intptr_t slide){
 dispatch_async(dispatch_get_main_queue(),^{crMenuBind();});
}
__attribute__((constructor)) static void crMenuStart(void){@autoreleasepool{
 if(![NSBundle.mainBundle.bundleIdentifier isEqual:@"com.apple.springboard"])return;
 crLog(@"ZZCraneRuleMenu dylib 已加载 0.6.4");
 _dyld_register_func_for_add_image(crMenuImage);
 dispatch_async(dispatch_get_main_queue(),^{crMenuBind();});
 // CraneSB/libcrane may load after us; image-add covers most cases, these
 // retries cover a sharedManager that was not ready on first bind.
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(2*NSEC_PER_SEC)),dispatch_get_main_queue(),^{crMenuBind();});
 dispatch_after(dispatch_time(DISPATCH_TIME_NOW,(int64_t)(10*NSEC_PER_SEC)),dispatch_get_main_queue(),^{crMenuBind();});
}}
#endif
