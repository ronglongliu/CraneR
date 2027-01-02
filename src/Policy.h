#pragma once
#import <Foundation/Foundation.h>
#import <CommonCrypto/CommonDigest.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <dlfcn.h>
#include <sys/stat.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <string.h>
#ifndef CR_BASE
#define CR_BASE @"/var/jb/var/mobile/Library/CraneRule"
#endif
static BOOL crText(id s){return [s isKindOfClass:NSString.class]&&[s length]>0;}
static BOOL crAlphaNum(unichar c){return (c>='0'&&c<='9')||(c>='A'&&c<='Z')||(c>='a'&&c<='z');}
static BOOL crApp(id s){
 if(!crText(s)||[s length]>220||![s containsString:@"."])return NO;
 BOOL part=NO;
 for(NSUInteger i=0;i<[s length];i++){
  unichar c=[s characterAtIndex:i];
  if(c=='.'){if(!part)return NO;part=NO;continue;}
  if(!crAlphaNum(c)&&c!='-')return NO;
  part=YES;
 }
 return part;
}
static NSString *crCID(id s){
 if(!crText(s))return nil;
 if([s isEqual:@"DEFAULT"])return s;
 return [s length]==36?[[NSUUID alloc] initWithUUIDString:s].UUIDString:nil;
}
static BOOL crToken(id s){
 if(!crText(s)||[s length]>40||!crAlphaNum([s characterAtIndex:0]))return NO;
 for(NSUInteger i=1;i<[s length];i++){unichar c=[s characterAtIndex:i];if(!crAlphaNum(c)&&c!='-'&&c!='_')return NO;}
 return YES;
}
static NSString *crFilename(NSString *app,NSString *cid){
 cid=crCID(cid);if(!crApp(app)||!cid)return nil;
 NSData *src=[[NSString stringWithFormat:@"rule1:%@:%@",app,cid] dataUsingEncoding:NSUTF8StringEncoding];
 uint8_t digest[CC_SHA256_DIGEST_LENGTH];CC_SHA256(src.bytes,(CC_LONG)src.length,digest);
 NSMutableString *out=[NSMutableString stringWithString:@"p-"];
 for(size_t i=0;i<sizeof(digest);i++)[out appendFormat:@"%02x",digest[i]];
 return out;
}
static const uint8_t *crUUID(const struct mach_header *h){
 if(!h||h->magic!=MH_MAGIC_64||h->sizeofcmds>1024*1024)return NULL;
 const uint8_t *p=(const uint8_t *)h+sizeof(struct mach_header_64),*end=p+h->sizeofcmds;
 for(uint32_t i=0;i<h->ncmds&&end-p>=sizeof(struct load_command);i++){
  const struct load_command *l=(const void *)p;
  if(l->cmdsize<sizeof(*l)||l->cmdsize>(size_t)(end-p))return NULL;
  if(l->cmd==LC_UUID&&l->cmdsize==sizeof(struct uuid_command))return ((const struct uuid_command *)l)->uuid;
  p+=l->cmdsize;
 }
 return NULL;
}
static BOOL crExact(const struct mach_header *h,NSString *arm,NSString *armE){
 const uint8_t *b=crUUID(h);if(!b)return NO;
 NSString *u=[[NSUUID alloc] initWithUUIDBytes:b].UUIDString;return [u isEqual:arm]||[u isEqual:armE];
}
static int crDir(void){
 int fd=open(CR_BASE.fileSystemRepresentation,O_RDONLY|O_NOFOLLOW|O_DIRECTORY|O_CLOEXEC);if(fd<0)return fd;
 struct stat st;if(fstat(fd,&st)||!S_ISDIR(st.st_mode)||st.st_uid!=501||(st.st_mode&0077)){close(fd);errno=EPERM;return -1;}
 return fd;
}
typedef NS_ENUM(uint8_t, CRState){CRUnset,CRPaired,CRUnknown};
static CRState crReadAt(int dir,NSString *file,NSString **value){
 if(value)*value=nil;if(!file)return CRUnknown;
 int fd=openat(dir,file.fileSystemRepresentation,O_RDONLY|O_NONBLOCK|O_NOFOLLOW|O_CLOEXEC);
 if(fd<0)return errno==ENOENT?CRUnset:CRUnknown;
 struct stat st;char buf[41];ssize_t n=-1;
 if(!fstat(fd,&st)&&S_ISREG(st.st_mode)&&st.st_uid==501&&st.st_nlink==1&&!(st.st_mode&0077)&&st.st_size>0&&st.st_size<sizeof(buf)){
  n=read(fd,buf,sizeof(buf));if(n!=st.st_size)n=-1;
 }
 close(fd);if(n<1)return CRUnknown;
 NSString *token=[[NSString alloc] initWithBytes:buf length:(NSUInteger)n encoding:NSASCIIStringEncoding];
 if(!crToken(token))return CRUnknown;if(value)*value=token;return CRPaired;
}
static CRState crLookup(NSString *app,NSString *cid,NSString **value){
 if(value)*value=nil;NSString *file=crFilename(app,cid);if(!file)return CRUnknown;
 int dir=crDir();if(dir<0)return errno==ENOENT?CRUnset:CRUnknown;
 CRState s=crReadAt(dir,file,value);close(dir);return s;
}
// 0.6.0: version-agnostic helpers. crSig checks a method's return/argument
// TYPES only (via method_copyArgumentType, which carries no frame offsets),
// so it survives iOS/arch encoding-offset differences that exact type
// encoding string comparison did not. args: one char per explicit argument;
// '@' object, '?' block (@?), 'B' BOOL (B or legacy c), 'q' NSInteger-like
// (q/Q/i/I), ':' SEL, '#' Class, '*' anything.
static BOOL crSig(Method m,const char *ret,const char *args){
 if(!m)return NO;
 char rbuf[64];method_getReturnType(m,rbuf,sizeof(rbuf));
 if(ret&&rbuf[0]!=ret[0]&&!(ret[0]=='B'&&(rbuf[0]=='B'||rbuf[0]=='c')))return NO;
 NSUInteger want=args?strlen(args):0;
 if(method_getNumberOfArguments(m)!=want+2)return NO;
 for(NSUInteger i=0;i<want;i++){
  char *t=method_copyArgumentType(m,(unsigned)(i+2));
  if(!t)return NO;
  char c=args[i];BOOL ok=YES;
  if(c=='*')ok=YES;
  else if(c=='?')ok=(t[0]=='@'&&t[1]=='?');
  else if(c=='B')ok=(t[0]=='B'||t[0]=='c');
  else if(c=='q')ok=(t[0]=='q'||t[0]=='Q'||t[0]=='i'||t[0]=='I');
  else ok=(t[0]==c);
  free(t);
  if(!ok)return NO;
 }
 return YES;
}
// Address range [base,end) of a loaded image, from its LC_SEGMENT_64s.
// Used for "caller/block-invoke lies inside CraneSB" feature matching,
// which needs no per-version offsets.
static BOOL crImageRange(const struct mach_header *h,uintptr_t *base,uintptr_t *end){
 if(!h||h->magic!=MH_MAGIC_64||h->sizeofcmds>1024*1024)return NO;
 const uint8_t *p=(const uint8_t *)h+sizeof(struct mach_header_64),*lim=p+h->sizeofcmds;
 uint64_t textVM=0,maxEnd=0;BOOL haveText=NO;
 for(uint32_t i=0;i<h->ncmds&&lim-p>=sizeof(struct load_command);i++){
  const struct load_command *l=(const void *)p;
  if(l->cmdsize<sizeof(*l)||l->cmdsize>(size_t)(lim-p))return NO;
  if(l->cmd==LC_SEGMENT_64&&l->cmdsize>=sizeof(struct segment_command_64)){
   const struct segment_command_64 *s=(const void *)p;
   if(!strncmp(s->segname,"__TEXT",16)){textVM=s->vmaddr;haveText=YES;}
   uint64_t e=s->vmaddr+s->vmsize;if(e>maxEnd)maxEnd=e;
  }
  p+=l->cmdsize;
 }
 if(!haveText||maxEnd<=textVM)return NO;
 if(base)*base=(uintptr_t)h;
 if(end)*end=(uintptr_t)h+(uintptr_t)(maxEnd-textVM);
 return YES;
}
static BOOL crInRange(uintptr_t ptr,uintptr_t base,uintptr_t end){
 return base&&end>base&&ptr>=base&&ptr<end;
}

// 0.6.1: exit-fallback setting, shared by Preferences (writer) and
// SpringBoard (reader) via a token file in the binding directory.
// Values: "off" (default, absent file = off), "prev" (restore the CR-OUT
// region recorded just before the container launch switch), or a single
// region letter a..h (always fall back to that region).
static BOOL crFallbackToken(NSString *s){
 if([s isEqual:@"off"]||[s isEqual:@"prev"])return YES;
 return [s length]==1&&[s characterAtIndex:0]>='a'&&[s characterAtIndex:0]<='h';
}
static NSString *crFallbackSetting(void){
 int dir=crDir();if(dir<0)return @"off";
 NSString *value=nil;CRState st=crReadAt(dir,@"fallback-setting",&value);close(dir);
 return (st==CRPaired&&crFallbackToken(value))?value:@"off";
}
// 0.6.4: "连带切换 CR-OUT" switch, same token-file mechanism.
// Absent/invalid file = ON (legacy behaviour: codename-letter bindings
// also switch CR-OUT). "off" = codename-letter bindings switch only
// their CR group. Pure-letter, profile, defaults-restore and exit
// fallback behaviour is unaffected.
static BOOL crOutLinkSetting(void){
 int dir=crDir();if(dir<0)return YES;
 NSString *value=nil;CRState st=crReadAt(dir,@"outlink-setting",&value);close(dir);
 return !(st==CRPaired&&[value isEqual:@"off"]);
}
#ifdef CR_WRITER
static BOOL crWrite(NSString *app,NSString *cid,NSString *old,NSString *newToken){
 if(geteuid()!=501||(newToken&&!crToken(newToken)))return NO;
 NSString *file=crFilename(app,cid);if(!file)return NO;
 if(mkdir(CR_BASE.fileSystemRepresentation,0700)&&errno!=EEXIST)return NO;
 int d=crDir();if(d<0)return NO;
 NSString *found=nil;CRState state=crReadAt(d,file,&found);
 if(state==CRUnknown||!(found==old||[found isEqual:old])){close(d);return NO;}
 const char *dst=file.fileSystemRepresentation;BOOL ok=YES;
 if(newToken){
  NSString *tmpName=[@"tmp-" stringByAppendingString:NSUUID.UUID.UUIDString];const char *tmp=tmpName.fileSystemRepresentation;
  int fd=openat(d,tmp,O_CREAT|O_EXCL|O_NOFOLLOW|O_WRONLY|O_CLOEXEC,0600);ok=fd>=0;
  if(ok){
   const char *p=newToken.UTF8String;size_t n=strlen(p);ok=write(fd,p,n)==(ssize_t)n&&!fsync(fd);
   if(close(fd))ok=NO;
   if(ok)ok=renameat(d,tmp,d,dst)==0;
   if(!ok)unlinkat(d,tmp,0);
  }
 }else if(state==CRPaired)ok=unlinkat(d,dst,0)==0;
 close(d);return ok;
}

static BOOL crWriteFallback(NSString *token){
 if(geteuid()!=501||!crFallbackToken(token))return NO;
#ifdef CR_ROOTHIDE
 crEnsureBaseDir();
#else
 if(mkdir(CR_BASE.fileSystemRepresentation,0700)&&errno!=EEXIST)return NO;
#endif
 int d=crDir();if(d<0)return NO;
 NSString *tmpName=[@"tmp-" stringByAppendingString:NSUUID.UUID.UUIDString];
 const char *tmp=tmpName.fileSystemRepresentation;
 int fd=openat(d,tmp,O_CREAT|O_EXCL|O_NOFOLLOW|O_WRONLY|O_CLOEXEC,0600);
 BOOL ok=fd>=0;
 if(ok){
  const char *p=token.UTF8String;size_t n=strlen(p);
  ok=write(fd,p,n)==(ssize_t)n&&!fsync(fd);
  if(close(fd))ok=NO;
  if(ok)ok=renameat(d,tmp,d,"fallback-setting")==0;
  if(!ok)unlinkat(d,tmp,0);
 }
 close(d);return ok;
}

static BOOL crWriteOutLink(BOOL on){
 if(geteuid()!=501)return NO;
#ifdef CR_ROOTHIDE
 crEnsureBaseDir();
#else
 if(mkdir(CR_BASE.fileSystemRepresentation,0700)&&errno!=EEXIST)return NO;
#endif
 int d=crDir();if(d<0)return NO;
 NSString *tmpName=[@"tmp-" stringByAppendingString:NSUUID.UUID.UUIDString];
 const char *tmp=tmpName.fileSystemRepresentation;
 int fd=openat(d,tmp,O_CREAT|O_EXCL|O_NOFOLLOW|O_WRONLY|O_CLOEXEC,0600);
 BOOL ok=fd>=0;
 if(ok){
  const char *p=on?"on":"off";size_t n=strlen(p);
  ok=write(fd,p,n)==(ssize_t)n&&!fsync(fd);
  if(close(fd))ok=NO;
  if(ok)ok=renameat(d,tmp,d,"outlink-setting")==0;
  if(!ok)unlinkat(d,tmp,0);
 }
 close(d);return ok;
}
#endif
