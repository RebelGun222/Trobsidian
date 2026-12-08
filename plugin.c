/* Trobsidian stage 1: a single stock TrorPad center pane.
 * Note contents come only from the explicitly chosen workspace, never from
 * a native editor snapshot. This is intentionally a read-only API 8 prototype.
 */
#include <stdint.h>
#include <stddef.h>
#include <string.h>
#include "vendor/md4c/md4c.h"
#include "vendor/md4c/entity.h"
#define MARKDOWN_FLAGS (MD_FLAG_NOHTML | MD_FLAG_TABLES | MD_FLAG_STRIKETHROUGH | MD_FLAG_TASKLISTS | MD_FLAG_WIKILINKS)
#define N (512*1024)
#define J (8*1024*1024)
static char linebuf[N], panel[J];
#include "host_abi.h"

static unsigned chars(const char*s,size_t n){unsigned x=0;for(size_t i=0;i<n;i++)if(((unsigned char)s[i]&192)!=128)x++;return x;}
static uint64_t hash(const char*s){uint64_t h=UINT64_C(14695981039346656037);for(;*s;s++)h=(h^(unsigned char)*s)*UINT64_C(1099511628211);return h;}
static int markdown_path(const char*s){const char*d=0;for(;*s;s++){if(*s=='/'||*s=='\\')d=0;else if(*s=='.')d=s;}if(!d)return 0;char ext[16];if(len(d)>=sizeof ext)return 0;cp(ext,sizeof ext,d);for(char*p=ext;*p;p++)if(*p>='A'&&*p<='Z')*p+=32;return eq(ext,".md")||eq(ext,".markdown");}
static void node(B*b,const char*kind,const char*value){add(b,"{\"type\":");quote(b,kind);add(b,",\"text\":");quote(b,value);putc_(b,'}');}
static void child(B*b){if(b->n&&b->s[b->n-1]!='[')putc_(b,',');}
static void textnode(B*b,const char*kind,const char*value){child(b);node(b,kind,value);}
static void button(B*b,const char*id,const char*label,int primary){child(b);add(b,"{\"type\":\"button\",\"id\":");quote(b,id);add(b,",\"text\":");quote(b,label);if(primary)add(b,",\"primary\":true");putc_(b,'}');}
static void muted(B*b,const char*value){child(b);add(b,"{\"type\":\"text\",\"small\":true,\"text\":");quote(b,value);putc_(b,'}');}
static void rule(B*b){child(b);add(b,"{\"type\":\"separator\"}");}
static void startcol(B*b,const char*kind){child(b);add(b,"{\"type\":");quote(b,kind);add(b,",\"children\":[");}
static void endcol(B*b){add(b,"]}");}
static void startpanel(B*b){add(b,"{\"type\":\"column\",\"children\":[");}
static void publish(B*b,const char*id){endcol(b);if(b->fail){notify("Trobsidian: панель слишком большая");return;}B r=req("panel");add(&r,"\"id\":");quote(&r,id);add(&r,",\"ui\":");add(&r,b->s);send(&r);}
#include "reading.h"
#include "isolated_workspace.h"
