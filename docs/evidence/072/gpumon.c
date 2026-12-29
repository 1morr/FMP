// 讀 GPU 各時脈待了多久、用了多少電（IOReport，免 root，只讀）。標準輸入每來一行就印
// 一行累計值，兩行相減就是那一段的。clang -O2 -framework CoreFoundation -o gpumon gpumon.c
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <stdio.h>
typedef CFDictionaryRef D;
static void text(CFStringRef s, char *b, int n) { if (!s || !CFStringGetCString(s, b, n, kCFStringEncodingUTF8)) b[0] = 0; }
int main(void) {
  void *l = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW);
  if (!l) { puts("{}"); return 1; }
#define F(r, n, ...) r (*n)(__VA_ARGS__) = dlsym(l, "IOReport" #n)
  F(CFMutableDictionaryRef, CopyChannelsInGroup, CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
  F(void, MergeChannels, D, D, CFTypeRef);
  F(CFTypeRef, CreateSubscription, void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
  F(D, CreateSamples, CFTypeRef, CFMutableDictionaryRef, CFTypeRef);
  F(CFStringRef, ChannelGetChannelName, D);
  F(CFStringRef, ChannelGetUnitLabel, D);
  F(int, StateGetCount, D);
  F(CFStringRef, StateGetNameForIndex, D, int);
  F(int64_t, StateGetResidency, D, int);
  F(int64_t, SimpleGetIntegerValue, D, int);
  CFMutableDictionaryRef c = CopyChannelsInGroup(CFSTR("GPU Stats"), CFSTR("GPU Performance States"), 0, 0, 0);
  D e = CopyChannelsInGroup(CFSTR("Energy Model"), NULL, 0, 0, 0);
  if (e) MergeChannels(c, e, NULL);
  CFMutableDictionaryRef sub = NULL;
  CFTypeRef s = CreateSubscription(NULL, c, &sub, 0, NULL);
  char line[64], a[128], u[32];
  while (fgets(line, sizeof line, stdin)) {
    D r = CreateSamples(s, sub, NULL);
    CFArrayRef all = CFDictionaryGetValue(r, CFSTR("IOReportChannels"));
    printf("{");
    int first = 1;
    for (CFIndex i = 0; i < CFArrayGetCount(all); i++) {
      D x = CFArrayGetValueAtIndex(all, i);
      text(ChannelGetChannelName(x), a, sizeof a);
      if (!strcmp(a, "GPUPH")) {
        for (int j = 0; j < StateGetCount(x); j++) {
          text(StateGetNameForIndex(x, j), a, sizeof a);
          printf("%s\"%s\":%lld", first ? "" : ",", a, StateGetResidency(x, j)); first = 0;
        }
      } else if (!strcmp(a, "GPU Energy")) {
        text(ChannelGetUnitLabel(x), u, sizeof u);
        printf("%s\"energy_%s\":%lld", first ? "" : ",", u, SimpleGetIntegerValue(x, 0)); first = 0;
      }
    }
    puts("}"); fflush(stdout); CFRelease(r);
  }
}
