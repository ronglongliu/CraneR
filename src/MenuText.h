#pragma once
#import "Policy.h"
#import <UIKit/UIKit.h>
// No new action, launch handler, auth or network logic: decorate a native title.
static NSString *crMenuText(NSString *title,NSString *app,NSString *cid){
 if(!crText(title)||!crApp(app)||!crCID(cid))return title;
 NSString *label=nil;CRState state=crLookup(app,cid,&label);
 NSString *status=state==CRPaired?[NSString stringWithFormat:@"线路 %@",label]:state==CRUnset?@"未绑定":@"状态未知";
 return [NSString stringWithFormat:@"%@ · %@",title,status];
}
