#import <Cocoa/Cocoa.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <objc/message.h>
static NSString *rgb(NSColor *c){ NSColor *r=[c colorUsingColorSpace:NSColorSpace.sRGBColorSpace]; return r?[NSString stringWithFormat:@"#%02X%02X%02X a%.2f",(int)round(r.redComponent*255),(int)round(r.greenComponent*255),(int)round(r.blueComponent*255),r.alphaComponent]:c.description; }
static void dumpClass(Class c){ if(!c){puts("no class");return;} printf("== %s : %s\n",class_getName(c),class_getName(class_getSuperclass(c)));
 for(int m=0;m<2;m++){unsigned n;Method*l=class_copyMethodList(m?object_getClass(c):c,&n);for(unsigned i=0;i<n;i++)printf(" %c %s %s\n",m?'+':'-',sel_getName(method_getName(l[i])),method_getTypeEncoding(l[i]));}
 unsigned n; Ivar*iv=class_copyIvarList(c,&n);for(unsigned i=0;i<n;i++)printf("  ivar %s %s\n",ivar_getName(iv[i]),ivar_getTypeEncoding(iv[i])); }
static void colors(const char*t){ printf("%s accent=%s content=%s text=%s\n",t,rgb(NSColor.controlAccentColor).UTF8String,rgb(NSColor.selectedContentBackgroundColor).UTF8String,rgb(NSColor.selectedTextBackgroundColor).UTF8String); fflush(stdout);}
int main(int argc,char**argv){@autoreleasepool{
 setvbuf(stdout,NULL,_IOLBF,0);
 NSString*mode=@(argv[1]); [NSApplication sharedApplication];
 if([mode isEqual:@"colors"]){ colors(argc>2?argv[2]:""); return 0; }
 if([mode isEqual:@"classes"]){
  dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",RTLD_NOW);
  int n=objc_getClassList(NULL,0);Class*l=(Class*)malloc(n*sizeof(Class));n=objc_getClassList(l,n);
  for(int i=0;i<n;i++){const char*s=class_getName(l[i]); if(strstr(s,"IconAppearance")) dumpClass(l[i]);}
  unsigned k;Method*m=class_copyMethodList(object_getClass(NSColor.class),&k);for(unsigned i=0;i<k;i++){const char*s=sel_getName(method_getName(m[i])); if(strcasestr(s,"accent")||strcasestr(s,"hardware")||strcasestr(s,"highlight"))printf("NSColor + %s %s\n",s,method_getTypeEncoding(m[i]));}
  return 0; }
 if([mode isEqual:@"notify"]){ for(NSString*x in @[@"AppleColorPreferencesChangedNotification",@"AppleAquaColorVariantChanged"]) [NSDistributedNotificationCenter.defaultCenter postNotificationName:x object:nil userInfo:nil deliverImmediately:YES]; [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.3]]; return 0; }
 if([mode isEqual:@"names"]||[mode isEqual:@"save"]||[mode isEqual:@"set"]||[mode isEqual:@"get"]){
  dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight",RTLD_NOW);
  Class c=NSClassFromString(@"SLSIconAppearanceConfiguration");
  if([mode isEqual:@"names"]){ for(unsigned i=0;i<16;i++){ NSString*n=((id(*)(id,SEL,unsigned))objc_msgSend)(c,@selector(localizedNameForTintColorName:),i); printf("name %u %s\n",i,n.description.UTF8String);} 
   ((void(*)(id,SEL,id))objc_msgSend)(c,@selector(enumerateTintColorNames:),^(unsigned n,void*x){printf("enum %u\n",n);}); return 0;}
  id o=((id(*)(id,SEL))objc_msgSend)(c,@selector(fetchCurrentIconAppearanceConfiguration));
  #define U(s) ((unsigned(*)(id,SEL))objc_msgSend)(o,@selector(s))
  CGColorRef k=((CGColorRef(*)(id,SEL))objc_msgSend)(o,@selector(otherIconTintColor));
  printf("current theme=%u tint=%u appearance=%u other=%s\n",U(iconAppearanceTheme),U(iconTintColorName),U(appearanceTheme),k?[[(id)k description] UTF8String]:"nil");
  if([mode isEqual:@"get"])return 0;
  if([mode isEqual:@"set"]){ CGColorRef q=CGColorCreateSRGB(atof(argv[3]),atof(argv[4]),atof(argv[5]),1);
   ((void(*)(id,SEL,CGColorRef))objc_msgSend)(o,@selector(setOtherIconTintColor:),q); ((void(*)(id,SEL,unsigned))objc_msgSend)(o,@selector(setIconTintColorName:),atoi(argv[2])); }
  ((void(*)(id,SEL))objc_msgSend)(o,@selector(save)); puts("saved");
  [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:.5]]; return 0; }
 if([mode isEqual:@"icon"]){ NSImage*i=[NSWorkspace.sharedWorkspace iconForFile:@(argv[2])]; NSBitmapImageRep*r=[[NSBitmapImageRep alloc]initWithBitmapDataPlanes:NULL pixelsWide:128 pixelsHigh:128 bitsPerSample:8 samplesPerPixel:4 hasAlpha:YES isPlanar:NO colorSpaceName:NSDeviceRGBColorSpace bytesPerRow:0 bitsPerPixel:0];
  [NSGraphicsContext setCurrentContext:[NSGraphicsContext graphicsContextWithBitmapImageRep:r]]; [i drawInRect:NSMakeRect(0,0,128,128)]; [NSGraphicsContext.currentContext flushGraphics];
  printf("icon middle %s\n",rgb([r colorAtX:64 y:80]).UTF8String); return 0; }
 if([mode isEqual:@"watch"]){
  [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
  NSWindow*w=[[NSWindow alloc]initWithContentRect:NSMakeRect(20,60,360,220) styleMask:1 backing:2 defer:NO]; w.title=@"watch";
  NSTextView*t=[[NSTextView alloc]initWithFrame:NSMakeRect(10,110,340,90)]; t.string=@"This text is selected, in an app that was already open.";[w.contentView addSubview:t];
  NSButton*b=[NSButton buttonWithTitle:@"Default button" target:nil action:nil];b.frame=NSMakeRect(10,20,150,32);b.keyEquivalent=@"\r";[w.contentView addSubview:b];
  NSButton*x=[NSButton checkboxWithTitle:@"Check" target:nil action:nil];x.state=1;x.frame=NSMakeRect(180,20,90,32);[w.contentView addSubview:x];
  [w makeKeyAndOrderFront:nil];[NSApp activateIgnoringOtherApps:YES];[w makeFirstResponder:t];[t setSelectedRange:NSMakeRange(0,30)];
  __block NSString*last=nil; [NSTimer scheduledTimerWithTimeInterval:.3 repeats:YES block:^(NSTimer*_){NSString*s=[NSString stringWithFormat:@"%@ %@",rgb(NSColor.controlAccentColor),rgb(NSColor.selectedTextBackgroundColor)]; if(![s isEqual:last]){last=[s retain];colors("  live:");}}];
  [NSApp run]; }
}}
