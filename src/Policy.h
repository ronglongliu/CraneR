#pragma once
#import <Foundation/Foundation.h>
#import <CommonCrypto/CommonDigest.h>
#import <mach-o/dyld.h>
#import <mach-o/loader.h>
#import <objc/runtime.h>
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
static BOOL crABI(Method m,const char *abi){return m&&!strcmp(abi,method_getTypeEncoding(m));}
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
#endif
