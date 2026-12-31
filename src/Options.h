#pragma once
#import <UIKit/UIKit.h>
// 0.4.9: hierarchical route picker, options dynamic from CR-Bridge.js.
// GET https://cr-switch.loon/?list=1 returns
// {types:[不绑定,全局地区,按规则,配置档], regions:[{id,label}],
//  codes:[{id,label,group}], profiles:[{id,label}]}.
// Editing the script updates plugin pickers with no deb update; fetch
// failure falls back to the built-in defaults below. Three picker
// components: type -> region/code/profile -> region (按规则 only).
static NSDictionary *crDefaultOptionData(void){
 static NSDictionary *d;static dispatch_once_t once;
 dispatch_once(&once,^{
  NSMutableArray *regions=[NSMutableArray array],*codes=[NSMutableArray array];
  NSArray *rl=@[@"a · 日本策略",@"b · 美国策略",@"c · 香港策略",@"d · 台湾策略",
   @"e · 韩国策略",@"f · 新国策略",@"g · 全球手动",@"h · DIRECT 直连"];
  for(NSString *l in rl)[regions addObject:@{@"id":[l substringToIndex:1],@"label":l}];
  NSDictionary *cm=@{@"ai":@"CR-AI-meta-ai",@"twitter":@"CR-Twitter",@"appstore":@"CR-AppStore",
   @"openai":@"CR-OpenAI",@"tiktok":@"CR-TikTok",@"google":@"CR-Google",
   @"telegram":@"CR-Telegram",@"github":@"CR-GitHub",@"netflix":@"CR-Netflix",
   @"youtube":@"CR-Youtube",@"disney":@"CR-Disney",@"facebook":@"CR-Facebook",
   @"instagram":@"CR-Instagram",@"spotify":@"CR-Spotify",@"onedrive":@"CR-OneDrive",@"out":@"CR-OUT"};
  for(NSString *c in @[@"ai",@"twitter",@"appstore",@"openai",@"tiktok",@"google",@"telegram",
   @"github",@"netflix",@"youtube",@"disney",@"facebook",@"instagram",@"spotify",@"onedrive",@"out"])
   [codes addObject:@{@"id":c,@"label":[NSString stringWithFormat:@"%@ · %@",c,cm[c]],@"group":cm[c]}];
  d=@{@"types":@[@"不绑定",@"全局地区",@"按规则",@"配置档"],@"regions":regions,@"codes":codes,
   @"profiles":@[@{@"id":@"ai_us",@"label":@"ai_us · AI美国"},@{@"id":@"ai_jp",@"label":@"ai_jp · AI日本"},
    @{@"id":@"media_sg",@"label":@"media_sg · 流媒体新国"},@{@"id":@"social_sg",@"label":@"social_sg · 社交新国"}]};
 });
 return d;
}
static NSDictionary *crCachedOptionData;
static NSDictionary *crCurrentOptionData(void){
 return crCachedOptionData?:crDefaultOptionData();
}
static BOOL crValidOptionData(id json){
 if(![json isKindOfClass:NSDictionary.class]||![json[@"ok"] isEqual:@YES])return NO;
 for(NSString *k in @[@"regions",@"codes",@"profiles"]){
  if(![json[k] isKindOfClass:NSArray.class]||![json[k] count]||[json[k] count]>256)return NO;
  for(id item in json[k]){
   if(![item isKindOfClass:NSDictionary.class])return NO;
   if(![item[@"id"] isKindOfClass:NSString.class]||![item[@"label"] isKindOfClass:NSString.class])return NO;
   if([item[@"id"] length]>40||[item[@"label"] length]>200)return NO;
  }
 }
 return YES;
}
static void crFetchOptions(void (^completion)(NSDictionary *data)){
 @try{
  NSMutableURLRequest *req=[NSMutableURLRequest
   requestWithURL:[NSURL URLWithString:@"https://cr-switch.loon/?list=1"]
   cachePolicy:NSURLRequestReloadIgnoringLocalAndRemoteCacheData timeoutInterval:3];
  NSURLSessionConfiguration *cfg=NSURLSessionConfiguration.ephemeralSessionConfiguration;
  cfg.timeoutIntervalForRequest=3;cfg.timeoutIntervalForResource=3;cfg.waitsForConnectivity=NO;
  NSURLSession *session=[NSURLSession sessionWithConfiguration:cfg];
  [[session dataTaskWithRequest:req completionHandler:^(NSData *data,NSURLResponse *resp,NSError *err){
   NSDictionary *parsed=nil;
   if(!err&&data.length&&data.length<262144){
    id json=[NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if(crValidOptionData(json))parsed=json;
   }
   dispatch_async(dispatch_get_main_queue(),^{
    if(parsed)crCachedOptionData=parsed;
    if(completion)completion(parsed);
   });
  }] resume];
  [session finishTasksAndInvalidate];
 }@catch(NSException *e){
  dispatch_async(dispatch_get_main_queue(),^{if(completion)completion(nil);});
 }
}
static NSString *crLabelFromText(NSString *text){
 if(![text isKindOfClass:NSString.class]||!text.length)return nil;
 NSString *head=[[text componentsSeparatedByString:@"·"].firstObject
  stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
 if(!head.length||[head isEqual:@"不绑定"])return nil;
 return crToken(head)?head:nil;
}
@interface CRRoutePicker : NSObject <UIPickerViewDataSource,UIPickerViewDelegate>
@property (nonatomic,weak) UITextField *field;
@property (nonatomic,weak) UIPickerView *pickerView;
@property (nonatomic,copy) NSDictionary *data;
@property (nonatomic,copy) NSString *currentToken;
@property (nonatomic) NSInteger typeIdx, secondIdx, regionIdx;
- (void)refresh;
- (void)applyToken:(NSString *)token;
- (NSString *)selectedToken;
@end
@implementation CRRoutePicker
- (NSDictionary *)d{return self.data?:crCurrentOptionData();}
- (NSArray *)regions{return self.d[@"regions"];}
- (NSArray *)codes{return self.d[@"codes"];}
- (NSArray *)profiles{return self.d[@"profiles"];}
- (NSArray *)secondList{
 switch(self.typeIdx){
  case 1:return self.regions;
  case 2:return self.codes;
  case 3:return self.profiles;
  default:return @[];
 }
}
- (NSString *)selectedToken{
 switch(self.typeIdx){
  case 1:return self.regions.count?self.regions[MIN(self.secondIdx,(NSInteger)self.regions.count-1)][@"id"]:nil;
  case 2:{
   if(!self.codes.count||!self.regions.count)return nil;
   NSString *code=self.codes[MIN(self.secondIdx,(NSInteger)self.codes.count-1)][@"id"];
   NSString *region=self.regions[MIN(self.regionIdx,(NSInteger)self.regions.count-1)][@"id"];
   return [NSString stringWithFormat:@"%@-%@",code,region];
  }
  case 3:return self.profiles.count?self.profiles[MIN(self.secondIdx,(NSInteger)self.profiles.count-1)][@"id"]:nil;
  default:return nil;
 }
}
- (NSString *)displayText{
 NSString *token=[self selectedToken];
 if(!token)return @"不绑定";
 switch(self.typeIdx){
  case 1:return self.regions[MIN(self.secondIdx,(NSInteger)self.regions.count-1)][@"label"];
  case 2:{
   NSDictionary *c=self.codes[MIN(self.secondIdx,(NSInteger)self.codes.count-1)];
   NSDictionary *r=self.regions[MIN(self.regionIdx,(NSInteger)self.regions.count-1)];
   return [NSString stringWithFormat:@"%@ · %@ %@",token,c[@"group"]?:c[@"label"],r[@"label"]];
  }
  case 3:return self.profiles[MIN(self.secondIdx,(NSInteger)self.profiles.count-1)][@"label"];
  default:return token;
 }
}
- (void)syncField{self.field.text=[self displayText];}
- (void)applyToken:(NSString *)token{
 self.currentToken=token;self.typeIdx=0;self.secondIdx=0;self.regionIdx=0;
 if(token){
  for(NSUInteger i=0;i<self.regions.count;i++)
   if([self.regions[i][@"id"] isEqual:token]){self.typeIdx=1;self.secondIdx=(NSInteger)i;goto done;}
  for(NSUInteger i=0;i<self.profiles.count;i++)
   if([self.profiles[i][@"id"] isEqual:token]){self.typeIdx=3;self.secondIdx=(NSInteger)i;goto done;}
  NSArray *parts=[token componentsSeparatedByString:@"-"];
  if(parts.count==2){
   for(NSUInteger i=0;i<self.codes.count;i++)if([self.codes[i][@"id"] isEqual:parts[0]])
    for(NSUInteger j=0;j<self.regions.count;j++)if([self.regions[j][@"id"] isEqual:parts[1]]){
     self.typeIdx=2;self.secondIdx=(NSInteger)i;self.regionIdx=(NSInteger)j;goto done;}
  }
  // Unknown token (script changed): keep it visible as profile-like row.
  self.typeIdx=3;self.secondIdx=0;
 }
 done:
 [self.pickerView reloadAllComponents];
 [self.pickerView selectRow:self.typeIdx inComponent:0 animated:NO];
 if(self.secondList.count)[self.pickerView selectRow:MIN(self.secondIdx,(NSInteger)self.secondList.count-1) inComponent:1 animated:NO];
 if(self.typeIdx==2&&self.regions.count)[self.pickerView selectRow:self.regionIdx inComponent:2 animated:NO];
 [self syncField];
 if(token&&![[self selectedToken] isEqual:token])
  self.field.text=[token stringByAppendingString:@" · 当前绑定（选项已变更）"];
}
- (void)refresh{
 __weak typeof(self) weakSelf=self;
 crFetchOptions(^(NSDictionary *data){
  CRRoutePicker *p=weakSelf;if(!p||!data)return;
  NSString *keep=[p selectedToken]?:p.currentToken;
  p.data=data;
  [p applyToken:keep];
 });
}
- (NSInteger)numberOfComponentsInPickerView:(UIPickerView *)p{return 3;}
- (NSInteger)pickerView:(UIPickerView *)p numberOfRowsInComponent:(NSInteger)c{
 if(c==0)return 4;
 if(c==1)return MAX(1,(NSInteger)self.secondList.count);
 return self.typeIdx==2?MAX(1,(NSInteger)self.regions.count):1;
}
- (NSString *)pickerView:(UIPickerView *)p titleForRow:(NSInteger)r forComponent:(NSInteger)c{
 if(c==0)return @[@"不绑定",@"全局地区",@"按规则",@"配置档"][(NSUInteger)r];
 if(c==1){
  if(!self.secondList.count)return @"—";
  return self.secondList[MIN(r,(NSInteger)self.secondList.count-1)][@"label"];
 }
 if(self.typeIdx!=2||!self.regions.count)return @"—";
 return self.regions[MIN(r,(NSInteger)self.regions.count-1)][@"label"];
}
- (void)pickerView:(UIPickerView *)p didSelectRow:(NSInteger)r inComponent:(NSInteger)c{
 if(c==0){self.typeIdx=r;self.secondIdx=0;self.regionIdx=0;
  [p reloadComponent:1];[p reloadComponent:2];
  [p selectRow:0 inComponent:1 animated:NO];[p selectRow:0 inComponent:2 animated:NO];
 }else if(c==1)self.secondIdx=r;
 else self.regionIdx=r;
 self.currentToken=[self selectedToken];
 [self syncField];
}
@end
static CRRoutePicker *crAttachRoutePicker(UITextField *field,NSString *currentToken){
 CRRoutePicker *picker=[CRRoutePicker new];
 picker.field=field;
 UIPickerView *pv=[[UIPickerView alloc]init];
 pv.dataSource=picker;pv.delegate=picker;
 picker.pickerView=pv;
 field.inputView=pv;field.tintColor=UIColor.clearColor;
 [picker applyToken:currentToken];
 [picker refresh];
 return picker;
}
