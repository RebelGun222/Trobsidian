/* Trobsidian: WebAssembly plugin for TrorPad API 8. */
#include <stdint.h>
#include <stddef.h>
#include <wctype.h>
#include "vendor/md4c/md4c-html.h"
#include "vendor/md4c/entity.h"
#define MARKDOWN_FLAGS (MD_FLAG_NOHTML | MD_FLAG_TABLES | MD_FLAG_STRIKETHROUGH | MD_FLAG_TASKLISTS | MD_FLAG_WIKILINKS)
#define N (512*1024)
#define J (8*1024*1024)
#define MAX_NOTES 2048
#define MAX_DIRS 1024
#define SCAN_BYTES (1100*1024)
static char panel[J], doc[N], html[4*N], md[N], path[4096], root[4096], oldpath[4096], oldroot[4096], registry_root[4096], note_paths[MAX_NOTES][4096], tmp[N], linebuf[N], token[4096], idxbuf[N];
static unsigned count, mode, shown, api, note_count, revision;
static uint64_t digest;
static int has_doc, is_html, has_root, doc_too_large;
static char pending_text[4*N], pending_root[4096], pending_ext[16];
static int pending_create, pending_open, pending_preview, outline_visible, vault_context;
static char open_root[4096], quick_root[4096];
static int pending_quick;
static char dir_paths[MAX_DIRS][4096], scan_data[SCAN_BYTES], scan_root[4096], tree_root[4096], chosen_dir[4096], mkdir_root[4096];
static unsigned dir_count; static int scan_limited, pending_mkdir;
/* 1: MD source fallback, 2: HTML source, 3: reading */

static char error[512];
#include "host_abi.h"
static unsigned chars(const char*s,size_t n){unsigned x=0;for(size_t i=0;i<n;i++)if(((unsigned char)s[i]&192)!=128)x++;return x;}
static uint64_t hash(const char*s){uint64_t h=UINT64_C(14695981039346656037);for(;*s;s++)h=(h^(unsigned char)*s)*UINT64_C(1099511628211);return h;}
static int markdown_path(const char*s){const char*d=0;for(;*s;s++){if(*s=='/'||*s=='\\')d=0;else if(*s=='.')d=s;}if(!d)return 0;char ext[16];if(len(d)>=sizeof ext)return 0;cp(ext,sizeof ext,d);for(char*p=ext;*p;p++)if(*p>='A'&&*p<='Z')*p+=32;return eq(ext,".md")||eq(ext,".markdown");}
static const char* base(const char*s){const char*p=s;for(;*s;s++)if(*s=='/'||*s=='\\')p=s+1;return p;}
static int load_doc(void){const char*v=call0("info");has_doc=has_root=is_html=doc_too_large=0;path[0]=root[0]=doc[0]=0;if(!v)return 0;decode(field(v,"path"),path,sizeof path);decode(field(v,"root"),root,sizeof root);has_root=*root!=0;decode(field(v,"syntax"),token,sizeof token);if(!*path&&!*token)return 0;v=call0("text");if(!decode(v,doc,sizeof doc)){doc_too_large=v&&*v=='"';doc[0]=0;return 0;}has_doc=1;is_html=!markdown_path(path)&&(ends(path,".html")||ends(path,".htm")||ends(path,".HTML")||(starts(skip(doc),"<!DOCTYPE")||starts(skip(doc),"<!doctype"))||starts(skip(doc),"<html"));count=chars(doc,len(doc));return 1;}
#include "workspace_state.h"
static void status(void){
    if(api<5)return;
    B b=req("status");add(&b,"\"text\":");
    /* The host doesn't report which centre pane is foreground; never claim
       we're in Reading mode when the native source or another file is shown. */
    quote(&b,has_doc&&markdown_path(path)?"Trobsidian":"");
    add(&b,",\"tip\":\"Открыть чтение Trobsidian\"");send(&b);
}
static void storage_key(B*b){quote(b,"vaults");}
static void load_dirs(void);
static void load_registry(void){if(eq(root,registry_root))return;cp(registry_root,sizeof registry_root,root);note_count=dir_count=0;scan_root[0]=chosen_dir[0]=0;scan_limited=0;if(!*root)return;load_dirs();const char*v=call1("storage_get","key","vaults");const char*p=skip(v?v:"");if(*p!='{')return;p++;while(*skip(p)=='"'){p=skip(p);const char*e=endstr(p);if(!decode(p,token,sizeof token))break;p=skip(e);if(*p++!=':')break;p=skip(p);if(eq(token,root)&&*p=='['){p=skip(p+1);while(*p=='"'&&note_count<MAX_NOTES){if(decode(p,note_paths[note_count],4096))note_count++;p=skip(endstr(p));if(*p++!=',')break;p=skip(p);}return;}p=skip(endval(p));if(*p++!=',')break;}}
static void save_registry(void){/* preserve other vaults */const char*v=call1("storage_get","key","vaults");B b=req("storage_set");add(&b,"\"key\":\"vaults\",\"value\":{");int comma=0;const char*p=skip(v?v:"");if(*p=='{'){p=skip(p+1);while(*p=='"'){const char*start=p,*e=endstr(p);if(!decode(p,token,sizeof token))break;p=skip(e);if(*p++!=':')break;p=skip(endval(p));if(!eq(token,root)){if(comma)putc_(&b,',');addn(&b,start,p-start);comma=1;}if(*p++!=',')break;p=skip(p);}}if(comma)putc_(&b,',');quote(&b,root);add(&b,":[");for(unsigned i=0;i<note_count;i++){if(i)putc_(&b,',');quote(&b,note_paths[i]);}add(&b,"]}");send(&b);}
static const char* relative(const char*p);
static int same_path(const char*a,const char*b);
static void remember(void){if(!has_root||!markdown_path(path)||!relative(path))return;load_registry();for(unsigned i=0;i<note_count;i++)if(same_path(note_paths[i],path))return;if(note_count<MAX_NOTES){cp(note_paths[note_count++],4096,path);save_registry();}}
/* The host's FS API has no directory listing. Only explicit, confirmed local commands enumerate the vault. */
static int windows_root(void){return (root[0]&&root[1]==':')||starts(root,"\\\\");}
static int sep(char c){return c=='/'||c=='\\';}
/* Canonicalized paths from TrorPad may be verbatim Windows paths.
   Compare equivalent spelling only; the host still checks actual access. */
static const char*win_body(const char*s,int*unc){
    *unc=0;
    if(starts(s,"\\\\?\\")){
        s+=4;
        if(starts(s,"UNC\\")){*unc=1;return s+4;}
        return s;
    }
    if(starts(s,"\\\\")&&!starts(s,"\\\\.\\")){*unc=1;return s+2;}
    return s;
}
/* Compare normalized path spelling, not file identity. The host still
   verifies filesystem confinement. Fold single Unicode codepoints without
   NFC or multi-character expansion, and never write the folded form. */
static unsigned utf8_next(const char**pp,const char*end){
    const unsigned char*p=(const unsigned char*)*pp;
    unsigned c=*p++,width=0,min=0,x=0;
    if(c<128){*pp=(const char*)p;return c;}
    if(c>=0xc2&&c<=0xdf){width=1;min=0x80;x=c&31;}
    else if(c>=0xe0&&c<=0xef){width=2;min=0x800;x=c&15;}
    else if(c>=0xf0&&c<=0xf4){width=3;min=0x10000;x=c&7;}
    if(width&&(const unsigned char*)end-p>=(int)width){
        unsigned i=0;
        for(;i<width&&(p[i]&192)==128;i++)x=(x<<6)|(p[i]&63);
        if(i==width&&x>=min&&x<=0x10ffff&&!(x>=0xd800&&x<=0xdfff)){
            *pp=(const char*)(p+width);return x;
        }
    }
    *pp=(const char*)p;return 0x110000+c;
}
static unsigned win_next(const char**p,const char*e){
    unsigned c=utf8_next(p,e);
    if(c=='\\')return '/';
    if(c<=0x10ffff)return (unsigned)towupper((wint_t)c);
    return c;
}
static int path_part_equal(const char*a,size_t an,const char*b,size_t bn,int win){
    if(!win){if(an!=bn)return 0;for(size_t i=0;i<an;i++)if(a[i]!=b[i])return 0;return 1;}
    const char*ae=a+an,*be=b+bn;
    while(a<ae&&b<be)if(win_next(&a,ae)!=win_next(&b,be))return 0;
    return a==ae&&b==be;
}
static int same_path(const char*a,const char*b){
    if(!windows_root())return eq(a,b);
    int au,bu;a=win_body(a,&au);b=win_body(b,&bu);
    return au==bu&&path_part_equal(a,len(a),b,len(b),1);
}
static const char* relative(const char*p){
    const char*base=root;
    int win=windows_root(),au=0,bu=0;
    if(win){base=win_body(root,&au);p=win_body(p,&bu);if(au!=bu)return 0;}
    const char*end=base+len(base);
    while(end>base&&(win?sep(end[-1]):end[-1]=='/'))end--;
    if(end==base)return *p=='/'?p+1:0;
    if(win){
        const char*pe=p+len(p);
        while(base<end){if(p==pe||win_next(&base,end)!=win_next(&p,pe))return 0;}
    }else{
        while(base<end)if(!*p||*base++!=*p++)return 0;
    }
    return (win?sep(*p):*p=='/')?p+1:!*p?p:0;
}
static int windows_component_ok(const char*s,size_t n){
    if(s[n-1]=='.'||s[n-1]==' ')return 0;
    for(size_t i=0;i<n;i++)if(s[i]=='<'||s[i]=='>'||s[i]=='"'||s[i]=='|'||s[i]=='?'||s[i]=='*')return 0;
    size_t stem=0;while(stem<n&&s[stem]!='.')stem++;
    if(stem==3&&(path_part_equal(s,3,"CON",3,1)||path_part_equal(s,3,"PRN",3,1)||
       path_part_equal(s,3,"AUX",3,1)||path_part_equal(s,3,"NUL",3,1)))return 0;
    if(stem==4&&s[3]>='1'&&s[3]<='9'&&
       (path_part_equal(s,3,"COM",3,1)||path_part_equal(s,3,"LPT",3,1)))return 0;
    return 1;
}
static int may_reopen_active(void){
    /* 0.54 canonicalizes open_file paths and then compares native tab paths
       literally; reopening a non-verbatim Windows path can clone the tab. */
    return !windows_root()||starts(path,"\\\\?\\");
}
static int valid_rel(const char*s){
    if(!*s||sep(*s)||len(s)>3500)return 0;
    int win=windows_root();const char*a=s;
    for(const char*p=s;;p++){
        unsigned char c=*p;
        if(c&&(c<32||c=='\\'||c==':'))return 0;
        if(c=='/'||!c){
            size_t n=p-a;
            if(!n||(n==1&&*a=='.')||(n==2&&a[0]=='.'&&a[1]=='.'))return 0;
            if(path_part_equal(a,n,".git",4,win)||path_part_equal(a,n,".obsidian",9,win)||
               path_part_equal(a,n,".trash",6,win)||(win&&!windows_component_ok(a,n)))return 0;
            if(!c)return 1;a=p+1;
        }
    }
}
static int full_path(char*out,const char*rel){B b=buf(out,4096);add(&b,root);if(b.n&&!sep(b.s[b.n-1]))putc_(&b,windows_root()?'\\':'/');for(;*rel;rel++)putc_(&b,windows_root()&&*rel=='/'?'\\':*rel);return !b.fail;}
static void load_dirs(void){const char*v=call1("storage_get","key","vault_directories");const char*p=skip(v?v:"");if(*p!='{')return;p++;while(*skip(p)=='"'){p=skip(p);const char*e=endstr(p);if(!decode(p,token,sizeof token))break;p=skip(e);if(*p++!=':')break;p=skip(p);if(eq(token,root)&&*p=='['){p=skip(p+1);while(*p=='"'&&dir_count<MAX_DIRS){if(decode(p,dir_paths[dir_count],4096)&&relative(dir_paths[dir_count]))dir_count++;p=skip(endstr(p));if(*p++!=',')break;p=skip(p);}return;}p=skip(endval(p));if(*p++!=',')break;}}
static void save_dirs(void){const char*v=call1("storage_get","key","vault_directories");B b=req("storage_set");add(&b,"\"key\":\"vault_directories\",\"value\":{");int comma=0;const char*p=skip(v?v:"");if(*p=='{'){p=skip(p+1);while(*p=='"'){const char*start=p,*e=endstr(p);if(!decode(p,token,sizeof token))break;p=skip(e);if(*p++!=':')break;p=skip(endval(p));if(!eq(token,root)){if(comma)putc_(&b,',');addn(&b,start,p-start);comma=1;}if(*p++!=',')break;p=skip(p);}}if(comma)putc_(&b,',');quote(&b,root);add(&b,":[");for(unsigned i=0;i<dir_count;i++){if(i)putc_(&b,',');quote(&b,dir_paths[i]);}add(&b,"]}");send(&b);}
static void add_unique(char arr[][4096],unsigned*n,unsigned cap,const char*value){for(unsigned i=0;i<*n;i++)if(same_path(arr[i],value))return;if(*n>=cap){scan_limited=1;return;}cp(arr[(*n)++],4096,value);}
static const char* exec_local(const char*command,const char*reason){B b=req("exec");add(&b,"\"target\":\"local\",\"command\":");quote(&b,command);add(&b,",\"reason\":");quote(&b,reason);return send(&b);}
static int command_ok(const char*v){const char*c=field(v,"code");return c&&*c=='0'&&endval(c)==c+1;}
static int scan_vault(void){
    if(!has_root){notify("Сначала выберите папку базы знаний.");return 0;}
    const char*v=exec_local(windows_root()?"powershell.exe -NoProfile -NonInteractive -Command \"$ErrorActionPreference='Stop';[Console]::OutputEncoding=New-Object System.Text.UTF8Encoding($false);$root=(Get-Location).ProviderPath.TrimEnd('\\');function Walk($d){foreach($e in (Get-ChildItem -LiteralPath $d -Force | Sort-Object Name)){if($e.Attributes -band [IO.FileAttributes]::ReparsePoint){continue};$p='./'+$e.FullName.Substring($root.Length+1).Replace('\\','/');if($e.PSIsContainer){if($e.Name -in '.git','.obsidian','.trash'){continue};[Console]::WriteLine('D'+[char]9+$p);Walk $e.FullName}elseif($e.Extension -in '.md','.markdown'){[Console]::WriteLine('F'+[char]9+$p)}}};Walk (Get-Location).ProviderPath;[Console]::WriteLine('__TROBSIDIAN_END__')\"":"find . \\( -name .git -o -name .obsidian -o -name .trash \\) -prune -o \\( -type d -exec sh -c 'for p do printf \"D\\t%s\\n\" \"$p\"; done' sh {} + -o -type f \\( -iname '*.md' -o -iname '*.markdown' \\) -exec sh -c 'for p do printf \"F\\t%s\\n\" \"$p\"; done' sh {} + \\) && printf '__TROBSIDIAN_END__\\n'","Trobsidian: прочитать имена Markdown-файлов и папок выбранного хранилища. Без изменения файлов.");
    if(!command_ok(v)||!decode(field(v,"stdout"),scan_data,sizeof scan_data)){notify("Не удалось просканировать папку. Старый индекс сохранён.");return 0;}
    const char*tail="__TROBSIDIAN_END__";size_t n=len(scan_data);while(n&&(scan_data[n-1]=='\r'||scan_data[n-1]=='\n'))scan_data[--n]=0;
    if(!ends(scan_data,tail)||(n>len(tail)&&scan_data[n-len(tail)-1]!='\n')){notify("Список файлов неполный или превышен лимит вывода. Старый индекс сохранён.");return 0;}
    note_count=dir_count=0;scan_limited=0;chosen_dir[0]=0;
    const char*p=scan_data;while(*p){const char*e=p;while(*e&&*e!='\n')e++;const char*z=e;if(z>p&&z[-1]=='\r')z--;if(z-p>4&&p[1]=='\t'&&p[2]=='.'&&p[3]=='/'){cut(linebuf,sizeof linebuf,p+4,z);char full[4096];if(valid_rel(linebuf)&&full_path(full,linebuf)){if(*p=='D')add_unique(dir_paths,&dir_count,MAX_DIRS,full);else if(*p=='F'&&markdown_path(linebuf))add_unique(note_paths,&note_count,MAX_NOTES,full);}}
        p=*e?e+1:e;}
    cp(scan_root,sizeof scan_root,root);save_registry();save_dirs();revision++;return 1;
}
/* HTML export: no raw HTML or active content, escape all text. */
static int fence(const char*s){return starts(s,"```")?1:starts(s,"~~~")?2:0;}
static void html_output(const MD_CHAR*s,MD_SIZE n,void*user){addn(user,s,n);}
static int to_html(const char*s){
 B b=buf(html,sizeof html);
 add(&b,"<!doctype html>\n<html lang=\"ru\"><head><meta charset=\"utf-8\"><meta name=\"viewport\" content=\"width=device-width, initial-scale=1\"><meta http-equiv=\"Content-Security-Policy\" content=\"default-src \'none\'; style-src \'unsafe-inline\'; base-uri \'none\'; form-action \'none\'\"><title>Trobsidian</title><style>:root{color-scheme:light dark;--background:#fff;--text:#242424;--muted:#737373;--border:#ddd;--surface:#f4f4f4;--accent:#7253bf;--highlight:#fff0a5}\n@media(prefers-color-scheme:dark){:root{--background:#1e1e1e;--text:#dcddde;--muted:#a0a0a0;--border:#393939;--surface:#282828;--accent:#b296f3;--highlight:#695422}}\n*{box-sizing:border-box}html{background:var(--background);color:var(--text)}body{margin:0;font:16px/1.6 system-ui,-apple-system,BlinkMacSystemFont,\"Segoe UI\",sans-serif}main{max-width:900px;margin:0 auto;padding:52px 44px 72px;overflow-wrap:anywhere}h1,h2,h3,h4,h5,h6{line-height:1.28;font-weight:650;margin:1.5em 0 .55em}h1{font-size:1.75em}h2{font-size:1.5em}h3{font-size:1.25em}h4{font-size:1.125em}h5{font-size:1em}h6{font-size:.875em;color:var(--muted)}main>:first-child{margin-top:0}p{margin:0 0 1em}strong{font-weight:650}a,.wikilink{color:var(--accent);text-decoration:underline;text-underline-offset:2px}pre,code{background:var(--surface);border-radius:5px;font-family:ui-monospace,Consolas,monospace;font-size:.88em}code{padding:.12em .3em}pre{padding:1em;overflow:auto;line-height:1.5;overflow-wrap:normal}pre code{padding:0;font-size:inherit}blockquote{border-left:3px solid var(--accent);padding:.2em 0 .2em 1em;margin:1em 0;color:var(--muted)}blockquote p:last-child{margin-bottom:0}mark{background:var(--highlight);color:inherit}ul,ol{padding-left:1.65em;margin:.55em 0 1em}li{margin:.22em 0}li>ul,li>ol{margin:.2em 0}li.task-list-item{list-style:none;margin-left:-1.35em;padding-left:.2em}input[type=checkbox]{accent-color:var(--accent);margin-right:.45em}li.task-list-item:has(input:checked){color:var(--muted);text-decoration:line-through}hr{border:0;border-top:1px solid var(--border);margin:2em 0}table{border-collapse:collapse;display:block;max-width:100%;overflow-x:auto;margin:1em 0}th,td{border:1px solid var(--border);padding:.45em .75em;text-align:left}th{background:var(--surface);font-weight:650}::selection{background:var(--highlight)}@media(max-width:600px){main{padding:28px 20px 48px}}@media print{main{max-width:none;padding:0}}</style></head><body><main class=\"markdown-reading-view\">\n");
 int code=md_html(s,(MD_SIZE)len(s),html_output,&b,MARKDOWN_FLAGS,0);
 add(&b,"</main></body></html>\n");
 return !code&&!b.fail;
}
/* Basic HTML import, explicitly lossy. Ignore scripts/styles and metadata. */
static int to_md(const char*s){B b=buf(md,sizeof md);int ignore=0,pre=0,ordered=0,ord=0;while(*s){if(*s=='<'){const char*e=find(s,">");if(!e){add(&b,s);break;}cut(token,sizeof token,s+1,e);s=e+1;char*t=token;for(char*p=t;*p;p++)if(*p>='A'&&*p<='Z')*p+=32;int closing=*t=='/';if(closing)t++;char*space=t;while(*space&&!ws(*space)&&*space!='/')space++;char save=*space;*space=0;if(eq(t,"head")||eq(t,"script")||eq(t,"style")){if(closing){if(ignore)ignore--;}else ignore++;continue;}if(ignore)continue;if(t[0]=='h'&&t[1]>='1'&&t[1]<='6'&&!t[2]){if(closing)add(&b,"\n\n");else{if(b.n&&b.s[b.n-1]!='\n')putc_(&b,'\n');for(int i=0;i<t[1]-'0';i++)putc_(&b,'#');putc_(&b,' ');}}else if(eq(t,"strong")||eq(t,"b"))add(&b,"**");else if(eq(t,"em")||eq(t,"i"))add(&b,"*");else if(eq(t,"del")||eq(t,"s"))add(&b,"~~");else if(eq(t,"mark"))add(&b,"==");else if(eq(t,"pre")){add(&b,closing?"\n```\n\n":"\n```\n");pre=!closing;}else if(eq(t,"code")&&!pre)add(&b,"`");else if(eq(t,"p")||eq(t,"div")){if(closing)add(&b,"\n\n");}else if(eq(t,"br"))putc_(&b,'\n');else if(eq(t,"hr"))add(&b,"\n---\n");else if(eq(t,"ol")){ordered=!closing;ord=0;if(closing)putc_(&b,'\n');}else if(eq(t,"li")){if(closing)putc_(&b,'\n');else if(ordered){number(&b,++ord);add(&b,". ");}else add(&b,"- ");}else if(eq(t,"blockquote")){if(closing)add(&b,"\n\n");else add(&b,"> ");}else if(eq(t,"input")){*space=save;if(find(t,"checkbox"))add(&b,find(t,"checked")?"[x] ":"[ ] ");}continue;}
if(ignore){s++;continue;}if(*s=='&'){const char*e=find(s,";");if(e&&e-s<12){cut(token,sizeof token,s+1,e);unsigned c=0;if(eq(token,"amp"))c='&';else if(eq(token,"lt"))c='<';else if(eq(token,"gt"))c='>';else if(eq(token,"quot"))c='"';else if(eq(token,"apos")||eq(token,"#39"))c='\'';else if(eq(token,"nbsp"))c=' ';if(c){utf(&b,c);s=e+1;continue;}}}if(!pre&&ws(*s)){if(b.n&& !ws(b.s[b.n-1]))putc_(&b,' ');s++;}else putc_(&b,*s++);}return !b.fail;}
static void node(B*b,const char*kind,const char*value){add(b,"{\"type\":");quote(b,kind);add(b,",\"text\":");quote(b,value);putc_(b,'}');}
static void child(B*b){if(b->n&&b->s[b->n-1]!='[')putc_(b,',');}
static void textnode(B*b,const char*kind,const char*value){child(b);node(b,kind,value);}
static void button(B*b,const char*id,const char*label,int primary){child(b);add(b,"{\"type\":\"button\",\"id\":");quote(b,id);add(b,",\"text\":");quote(b,label);if(primary)add(b,",\"primary\":true");putc_(b,'}');}
static void muted(B*b,const char*value){child(b);add(b,"{\"type\":\"text\",\"small\":true,\"text\":");quote(b,value);putc_(b,'}');}
static void rule(B*b){child(b);add(b,"{\"type\":\"separator\"}");}
static void inputnode(B*b,const char*id,const char*value){child(b);add(b,"{\"type\":\"input\",\"id\":");quote(b,id);add(b,",\"multiline\":true,\"value\":");quote(b,value);putc_(b,'}');}
static void startcol(B*b,const char*kind){child(b);add(b,"{\"type\":");quote(b,kind);add(b,",\"children\":[");}
static void endcol(B*b){add(b,"]}");}
static void startpanel(B*b){add(b,"{\"type\":\"column\",\"children\":[");}
static void publish(B*b,const char*id){endcol(b);if(b->fail){notify("Trobsidian: панель слишком большая");return;}B r=req("panel");add(&r,"\"id\":");quote(&r,id);add(&r,",\"ui\":");add(&r,b->s);send(&r);}
static void makeid(char*out,const char*prefix,unsigned n){B b=buf(out,128);add(&b,prefix);number(&b,revision);putc_(&b,':');number(&b,n);}
static int getid(const char*id,const char*prefix,unsigned*out){if(!starts(id,prefix))return 0;id+=len(prefix);if(num(id)!=revision)return -1;while(*id&&*id!=':')id++;if(!*id)return -1;*out=num(id+1);return 1;}
#include "reading.h"
typedef struct { const char *label,*id; } MenuItem;
static const MenuItem note_actions[]={
    {"Быстрый переход","quick"},{"Ссылки заметки","note_links"},
    {"Открыть MD…","open_md"},{"Новая заметка","new_note"},{"HTML-код","html"},
    {"HTML-предпросмотр…","web_preview"},{"Сохранить как MD…","export_md"},{"Сохранить как HTML…","export_html"}
};
static const MenuItem vault_actions[]={
    {"Быстрый переход","quick"},{"Открыть MD…","open_md"},{"Открыть базу…","choose_vault"},
    {"Создать базу…","new_vault"},{"Новая папка…","new_folder"},{"Обновить дерево…","scan_vault"}
};
#define ITEMS(x) (sizeof(x)/sizeof(*(x)))
static void open_menu(int side){
    const MenuItem*items=side?vault_actions:note_actions;
    size_t n=side?ITEMS(vault_actions):ITEMS(note_actions);
    B b=begin_dialog("pick",side?"vault_menu":"note_menu",side?0:2);
    add(&b,",\"title\":");quote(&b,side?"Команды базы":"Команды заметки");
    add(&b,",\"items\":[");
    for(size_t i=0;i<n;i++){if(i)putc_(&b,',');quote(&b,items[i].label);}
    putc_(&b,']');send(&b);
}
static void notes_panel(void){
    B b=buf(panel,J);startpanel(&b);
    startcol(&b,"row");button(&b,"notes","Чтение",mode==3);button(&b,"write","MD",mode==1);
    button(&b,"vault","Файлы",0);button(&b,"note_menu","Ещё…",0);endcol(&b);
    if(doc_too_large){gap(&b,12);muted(&b,"Заметка превышает лимит предпросмотра (512 КБ). Откройте её в штатном редакторе.");publish(&b,"notes");return;}
    if(!has_doc){
        gap(&b,12);textnode(&b,"heading","Заметки");muted(&b,"Откройте заметку, чтобы начать.");
        startcol(&b,"row");button(&b,"open_md","Открыть MD…",0);button(&b,"new_note","Новая заметка",0);endcol(&b);
        publish(&b,"notes");return;
    }
    if(mode==3&&*path&&!is_html&&!markdown_path(path)){
        gap(&b,12);muted(&b,"Текущий файл не Markdown. Для кода используйте штатную вкладку TrorPad.");
        publish(&b,"notes");return;
    }
    const char*rel=has_root?relative(path):0;muted(&b,*path?(rel&&*rel?rel:base(path)):"Несохранённая заметка");
    gap(&b,12);
    char id[128];makeid(id,is_html?"source-html:":"source-md:",0);
    if(mode==2){
        if(is_html){inputnode(&b,id,doc);button(&b,"apply_hint","Применить правки",0);}
        else if(to_html(doc))textnode(&b,"code",html);
        else textnode(&b,"text","HTML слишком большой для экспорта.");
    } else if(mode==1){
        if(is_html){if(to_md(doc))textnode(&b,"code",md);}
        else {
            muted(&b,"Исходник той же заметки. После правок нажмите «Применить правки», затем Ctrl+S.");
            button(&b,"apply_hint","Применить правки",0);inputnode(&b,id,doc);
        }
    } else if(!*doc)muted(&b,"Пустая заметка. Нажмите MD, чтобы добавить текст.");
    else if(is_html){if(to_md(doc))render_reading(&b,md);}
    else render_reading(&b,doc);
    publish(&b,"notes");
}
static int direct_child(const char*parent,const char*item){const char*last=base(item);size_t n=(size_t)(last-item);while(n&&sep(item[n-1]))n--;char q[4096];cut(q,sizeof q,item,item+n);char p[4096];cp(p,sizeof p,parent);size_t z=len(p);while(z&&sep(p[z-1]))p[--z]=0;return same_path(q,p);}
static int cmp_path(const char*a,const char*b){while(*a&&*b){unsigned char x=*a++,y=*b++;if(x>='A'&&x<='Z')x+=32;if(y>='A'&&y<='Z')y+=32;if(x!=y)return x<y?-1:1;}return *a?1:*b?-1:0;}
static unsigned dir_order[MAX_DIRS],note_order[MAX_NOTES];
static void order_paths(char arr[][4096],unsigned*order,unsigned n){for(unsigned i=0;i<n;i++){unsigned j=i;while(j&&cmp_path(arr[order[j-1]],arr[i])>0){order[j]=order[j-1];j--;}order[j]=i;}}
static void tree_item(B*b,const char*id,const char*label){child(b);add(b,"{\"id\":");quote(b,id);add(b,",\"label\":");quote(b,label);}
static void directory_id(char*id,const char*name){
    /* Native egui remembers collapse state by id. Do not use document revision here. */
    uint64_t key=UINT64_C(14695981039346656037);
    for(const unsigned char*p=(const unsigned char*)name;*p;p++)key=(key^*p)*UINT64_C(1099511628211);
    cp(id,128,"dir:");
    for(unsigned i=0;i<16;i++)id[4+i]="0123456789abcdef"[(key>>(60-4*i))&15];
    id[20]=0;
}
static void folder_tree(B*b,const char*parent,unsigned depth){if(depth>32)return;for(unsigned j=0;j<dir_count;j++){unsigned i=dir_order[j];if(!direct_child(parent,dir_paths[i]))continue;char id[128];directory_id(id,dir_paths[i]);tree_item(b,id,base(dir_paths[i]));add(b,",\"open\":true,\"children\":[");folder_tree(b,dir_paths[i],depth+1);add(b,"]}");}
    for(unsigned j=0;j<note_count;j++){unsigned i=note_order[j];if(!direct_child(parent,note_paths[i]))continue;char id[128];makeid(id,"open:",i);tree_item(b,id,base(note_paths[i]));putc_(b,'}');}}
static void infer_parents(const char*item){const char*r=relative(item);if(!r)return;for(const char*p=r;*p;p++)if(sep(*p)){char q[4096];cut(q,sizeof q,item,p);add_unique(dir_paths,&dir_count,MAX_DIRS,q);}}
static void infer_dirs(void){/* Reconstruct ancestors of cached notes and newly created folders. */for(unsigned i=0;i<note_count;i++)infer_parents(note_paths[i]);unsigned n=dir_count;for(unsigned i=0;i<n;i++)infer_parents(dir_paths[i]);}
static void vault_tree(B*b){infer_dirs();order_paths(dir_paths,dir_order,dir_count);order_paths(note_paths,note_order,note_count);cp(tree_root,sizeof tree_root,root);char selected[128]="";for(unsigned i=0;i<note_count;i++)if(same_path(path,note_paths[i]))makeid(selected,"open:",i);child(b);add(b,"{\"type\":\"tree\",\"id\":\"vault_tree\",\"height\":460,\"selected\":");quote(b,selected);add(b,",\"items\":[");folder_tree(b,root,0);add(b,"]}");}
static void context_content(B*b);
static void vault_panel(void){
    B b=buf(panel,J);startpanel(&b);
    if(vault_context){context_content(&b);publish(&b,"vault");return;}
    textnode(&b,"heading",has_root?base(root):"База знаний");
    startcol(&b,"row");
    if(has_root)button(&b,"new_note","+ Заметка",0);
    else button(&b,"choose_vault","Открыть базу…",0);
    button(&b,"vault_menu","Ещё…",0);endcol(&b);
    if(has_root){
        if(scan_limited)muted(&b,"Часть файлов не вошла в индекс.");
        else if(!eq(root,scan_root))muted(&b,"Индекс: известные заметки.");
        else muted(&b,"Индекс: последний снимок папки.");
        vault_tree(&b);
        if(!note_count)muted(&b,"Пока нет заметок. Если база уже заполнена, обновите дерево через «Ещё…».");
    }
    if(has_doc&&!is_html)button(&b,"outline",outline_visible?"Скрыть оглавление":"Оглавление исходника",0);
    child(&b);add(&b,"{\"type\":\"select\",\"id\":\"note_context\",\"value\":\"Контекст заметки\",\"options\":[\"Свойства\",\"Обратные ссылки\",\"Закладки\"]}");
    if(has_doc&&!is_html&&outline_visible){
        textnode(&b,"heading","Оглавление исходника");
        MarkdownModel*m=model_for(&reading_model,doc);
        for(unsigned i=0;i<m->headings_count;i++){
            const NoteHeading*h=&m->headings[i];char id[128],label[550];
            B title=buf(label,sizeof label);
            for(unsigned k=1;k<h->level;k++)add(&title,"  ");
            add(&title,*h->title?h->title:"(без названия)");
            makeid(id,"jump:",i);button(&b,id,label,0);
        }
        if(!m->headings_count)muted(&b,"Нет доступных заголовков.");
        if(m->headings_limited)muted(&b,"Отображена только первая часть заголовков.");
    }
    publish(&b,"vault");
}
static void update(int force){load_doc();load_registry();remember();uint64_t h=hash(doc);int changed=h!=digest||!eq(path,oldpath)||!eq(root,oldroot);if(changed){revision++;digest=h;cp(oldpath,sizeof oldpath,path);cp(oldroot,sizeof oldroot,root);}if(force||changed){if(shown&1)notes_panel();if(shown&2)vault_panel();status();}}
static void graph_feed(int saved);
static void refresh(void){update(1);}
static void show(const char*id){call1("show_panel","id",id);shown|=eq(id,"notes")?1:2;refresh();graph_feed(0);}
static void select_at(unsigned pos){B b=req("select");add(&b,"\"anchor\":");number(&b,pos);add(&b,",\"head\":");number(&b,pos);send(&b);}
static int replace_at(unsigned start,unsigned end,const char*value){B b=req("replace");add(&b,"\"start\":");number(&b,start);add(&b,",\"end\":");number(&b,end);add(&b,",\"text\":");quote(&b,value);if(!send(&b)){notify("Не удалось изменить документ");return 0;}return 1;}
static int open_path(const char*s);
/* A native OpenPath is followed by activeChanged for a new tab. Defer
   reading activation until that event so the host's source-focus effect
   cannot override us, and an older opened event cannot trap tab focus. */
static char auto_target[4096], auto_root[4096], source_target[4096], source_root[4096];
static int saw_active;
static void cancel_auto(void){auto_target[0]=0;}
static int auto_enabled(void){
    if(api<5)return 0;
    const char*v=call1("setting","key","auto_read_on_open");
    return !v||!starts(v,"false");
}
static int readable_local_md(void){
    int local=path[0]=='/'||starts(path,"\\\\")||
        (path[0]&&path[1]==':'&&sep(path[2]));
    return local&&has_doc&&!is_html&&markdown_path(path)&&!find(path,"://");
}
static int restore_source_tab(void){
    cancel_auto();saw_active=1;
    cp(source_target,sizeof source_target,path);cp(source_root,sizeof source_root,root);
    if(open_path(path))return 1;
    source_target[0]=0;return 0;
}
static void track_opened_for_reading(void){
    cancel_auto();
    if(*source_target&&eq(root,source_root)&&same_path(path,source_target))return;
    source_target[0]=0;
    if(!readable_local_md()||!auto_enabled())return;
    cp(auto_target,sizeof auto_target,path);cp(auto_root,sizeof auto_root,root);
}
static int activate_opened_reading(void){
    int first=!saw_active;
    saw_active=1;
    int target=*auto_target&&eq(root,auto_root)&&same_path(path,auto_target);
    cancel_auto();
    int source=*source_target&&eq(root,source_root)&&same_path(path,source_target);
    source_target[0]=0;
    if(source||(!first&&!target)||!readable_local_md()||!auto_enabled())return 0;
    mode=3;show("notes");return 1;
}
static void reveal_source_at(unsigned pos,int open_source){
    select_at(pos);
    if(!open_source)return; /* Host has just opened this source tab. */
    if(has_root&&relative(path)&&may_reopen_active()&&restore_source_tab())return;
    notify("Позиция выбрана. Переключитесь на исходную вкладку TrorPad.");
}
static unsigned folded_heading_char(const char**p){
    const unsigned char*s=(const unsigned char*)*p;
    unsigned c=*s++;
    if((c==0xd0||c==0xd1)&&*s>=0x80&&*s<=0xbf){
        c=((c&31)<<6)|(*s++&63);
        if(c>=0x410&&c<=0x42f)c+=32;
        if(c==0x401)c=0x451;
    }else if(c>='A'&&c<='Z')c+=32;
    *p=(const char*)s;
    return c==' '?'-':c;
}
static int fragment_matches(const char*a,const char*b){
    if(eq(a,b))return 1;
    while(*a&&*b)if(folded_heading_char(&a)!=folded_heading_char(&b))return 0;
    return !*a&&!*b;
}
static int jump_fragment(const char*frag,int open_source){
    if(!*frag||*frag=='^')return 0;
    MarkdownModel*m=model_for(&reading_model,doc);
    unsigned found=0,pos=0;
    for(unsigned i=0;i<m->headings_count;i++)if(fragment_matches(m->headings[i].title,frag)){
        ++found;pos=m->headings[i].pos;
    }
    if(found!=1){
        notify(found?"Заголовок неоднозначен. Выберите его в оглавлении.":"Заголовок не найден.");
        return 0;
    }
    reveal_source_at(pos,open_source);return 1;
}
static int open_reading_to(const char*s,const char*fragment){
    char qualified[4096],previous[4096];
    const char*target=s;
    if(!relative(s)&&!sep(*s)&&!(s[0]&&s[1]==':')){
        if(!full_path(qualified,s))return 0;
        target=qualified;
    }
    cp(previous,sizeof previous,nav.target);
    cancel_navigation();
    if(same_path(target,path)){
        if(*fragment&&jump_fragment(fragment,1))return 1;
        mode=3;show("notes");return 1;
    }
    if(!open_path(target))return 0;
    cp(nav.target,sizeof nav.target,target);
    cp(nav.root,sizeof nav.root,root);
    cp(nav.origin,sizeof nav.origin,path);
    cp(nav.superseded,sizeof nav.superseded,previous);
    cp(nav.fragment,sizeof nav.fragment,fragment);
    return 1;
}
static int open_reading(const char*s){return open_reading_to(s,"");}
static int finish_reading_navigation(const char*event){
    if(!*nav.target)return 0;
    load_doc();
    if(!eq(root,nav.root)){cancel_navigation();return 0;}
    if(!same_path(path,nav.target)){
        if(eq(event,"activeChanged")&&!same_path(path,nav.origin)&&
           (!*nav.superseded||!same_path(path,nav.superseded)))cancel_navigation();
        return 0;
    }
    char fragment[1024];cp(fragment,sizeof fragment,nav.fragment);
    cancel_navigation();
    if(*fragment&&jump_fragment(fragment,0)){update(0);return 1;}
    mode=3;show("notes");return 1;
}
static void quick_label(char*out,const char*entry){
    const char*r=relative(entry);
    cp(out,4096,r&&*r?r:entry);
}
static void quick_pick(void){
    pending_quick=0;load_doc();load_registry();remember();
    if(!has_root||!note_count){notify("Откройте папку и хотя бы одну Markdown-заметку.");return;}
    cp(quick_root,sizeof quick_root,root);
    B b=begin_dialog("pick","quick_note",0);add(&b,",\"title\":\"Быстрый переход · известные заметки\",\"items\":[");
    order_paths(note_paths,note_order,note_count);
    for(unsigned i=0;i<note_count;i++){char label[4096];quick_label(label,note_paths[note_order[i]]);if(i)putc_(&b,',');quote(&b,label);}
    putc_(&b,']');pending_quick=send(&b)!=0;
}
static void quick_answer(const char*v){
    if(!pending_quick)return;
    pending_quick=0;char name[4096];
    if(!decode(v,name,sizeof name))return;
    load_doc();if(!has_root||!eq(root,quick_root))return;
    load_registry();
    for(unsigned i=0;i<note_count;i++){
        char label[4096];quick_label(label,note_paths[i]);
        if(eq(name,label)){
            if(!call1("read_file","path",note_paths[i])||!open_reading(note_paths[i]))notify("Заметка недоступна.");
            return;
        }
    }
}
static void prompt_open(void){pending_open=0;load_doc();if(!has_root){notify("Откройте готовый MD через Ctrl+O в Tror или выберите папку заметок.");return;}cp(open_root,sizeof open_root,root);pending_open=1;B b=begin_dialog("prompt","open_md_path",0);add(&b,",\"title\":\"Путь к существующему .md или .markdown в папке проекта\",\"value\":\"\"");if(!send(&b))pending_open=0;}
static void choose_vault(void){
    cancel_navigation();cancel_dialog();
    if(api<6){notify("Выберите папку в Tror или откройте файл через Ctrl+O.");return;}
    call1("open_folder","path","");
}
static void request_open(void){
    load_doc();if(has_root)prompt_open();
    else {notify("Выберите папку проекта, затем повторите «Открыть MD…».");choose_vault();}
}
static void open_answer(const char*v){if(!pending_open)return;pending_open=0;char name[4096];if(!decode(v,name,sizeof name))return;const char*a=skip(name);const char*z=a+len(a);while(z>a&&ws(z[-1]))z--;if(z>a+1&&*a=='"'&&z[-1]=='"'){a++;z--;}cut(name,sizeof name,a,z);if(!*name)return;load_doc();if(!has_root||!eq(root,open_root)){notify("Папка проекта изменилась. Повторите открытие.");return;}if(!markdown_path(name)){notify("Выберите файл с расширением .md или .markdown.");return;}const char*data=call1("read_file","path",name);if(!data){notify("Не удалось прочитать файл. Проверьте путь и границы папки проекта.");return;}if(!decode(data,tmp,sizeof tmp)){notify("Файл слишком большой или недоступен для Trobsidian (до 512 КБ).");return;}if(!open_reading(name))notify("Не удалось открыть Markdown-файл.");}

static void prompt_create(const char*name,const char*ext,const char*value){pending_preview=0;pending_create=0;if(!has_root){notify("Сначала откройте папку проекта Tror (хранилище заметок).");return;}if(len(value)>=sizeof pending_text){notify("Файл слишком большой.");return;}cp(pending_text,sizeof pending_text,value);cp(pending_root,sizeof pending_root,root);cp(pending_ext,sizeof pending_ext,ext);pending_create=1;B b=begin_dialog("prompt","create_file",0);add(&b,",\"title\":\"Имя нового файла (относительно папки проекта)\",\"value\":");quote(&b,name);if(!send(&b))pending_create=0;}
static int safe_name(const char*s){if(!*s||*s=='/'||*s=='\\'||len(s)>3500)return 0;const char*a=s;for(const char*p=s;;p++){unsigned char c=*p;if(c&& (c<32||c=='\\'||c==':'||c=='*'||c=='?'||c=='"'||c=='<'||c=='>'||c=='|'))return 0;if(c=='/'||!c){if(p==a||p[-1]=='.'||p[-1]==' '||*a==' ')return 0;if(!c)return 1;a=p+1;}}}
static void create_answer(const char*v){if(!pending_create)return;pending_create=0;int preview=pending_preview;pending_preview=0;char name[4096];if(!decode(v,name,sizeof name)||!*name)return;load_doc();if(!has_root||!eq(root,pending_root)){notify("Папка проекта изменилась. Повторите создание.");return;}if(!safe_name(name)){notify("Недопустимое имя. Используйте имя файла или относительный путь через /.");return;}B b={name,len(name),sizeof name,0};if(!ends(name,pending_ext))add(&b,pending_ext);if(b.fail||!valid_rel(name)){notify("Недопустимый путь новой заметки.");return;}
if(call1("read_file","path",name)){notify("Файл уже существует. Перезапись запрещена; выберите другое имя.");return;}const char*err=field(reply,"error");if(!decode(err,error,sizeof error)||(!find(error,"os error 2)")&&!find(error,"os error 3)"))){notify("Не удалось проверить существование файла; создание отменено.");return;}
B w=req("write_file");add(&w,"\"path\":");quote(&w,name);add(&w,",\"text\":");quote(&w,pending_text);if(!send(&w)){notify("Не удалось создать файл. Проверьте папку и разрешения.");return;}int html_file=ends(name,".html");if(html_file)mode=2;if(!(html_file?open_path(name):open_reading(name)))notify("Файл создан. Откройте его в дереве проекта.");else if(preview)notify("HTML-предпросмотр создан. В открытой вкладке HTML: Инструменты → Предпросмотр в браузере.");}
static void new_note(void){load_doc();load_registry();char name[4096];B b=buf(name,sizeof name);const char*r=*chosen_dir?relative(chosen_dir):0;if(r&&*r){for(;*r;r++)putc_(&b,sep(*r)?'/':*r);putc_(&b,'/');}add(&b,"Новая заметка.md");if(!b.fail)prompt_create(name,".md","# Новая заметка\n\n");}
static void new_folder(void){pending_mkdir=0;load_doc();load_registry();if(!has_root){notify("Сначала откройте базу знаний.");return;}cp(mkdir_root,sizeof mkdir_root,root);B b=begin_dialog("prompt","mkdir_path",0);add(&b,",\"title\":\"Новая папка (относительно базы)\",\"value\":");char name[4096];B n=buf(name,sizeof name);const char*r=*chosen_dir?relative(chosen_dir):0;if(r&&*r){for(;*r;r++)putc_(&n,sep(*r)?'/':*r);putc_(&n,'/');}add(&n,"Новая папка");quote(&b,name);pending_mkdir=send(&b)!=0;}
static void shell_quote(B*b,const char*s){putc_(b,'\'');for(;*s;s++){if(*s=='\'')add(b,"'\\''");else putc_(b,*s);}putc_(b,'\'');}
static void mkdir_answer(const char*v){if(!pending_mkdir)return;pending_mkdir=0;char name[4096];if(!decode(v,name,sizeof name)||!*name)return;load_doc();load_registry();if(!has_root||!eq(root,mkdir_root)||!safe_name(name)||!valid_rel(name)){notify("Некорректный путь или база изменилась.");return;}char command[32768];B b=buf(command,sizeof command);
    if(windows_root()){add(&b,"powershell.exe -NoProfile -NonInteractive -Command \"$ErrorActionPreference='Stop';$hex='");const char*h="0123456789abcdef";for(const unsigned char*p=(const unsigned char*)name;*p;p++){putc_(&b,h[*p>>4]);putc_(&b,h[*p&15]);}
        add(&b,"';$bytes=New-Object byte[] ($hex.Length/2);for($i=0;$i -lt $bytes.Length;$i++){$bytes[$i]=[Convert]::ToByte($hex.Substring($i*2,2),16)};$name=[Text.Encoding]::UTF8.GetString($bytes);$p=(Get-Location).ProviderPath;foreach($part in $name.Split('/')){$p=[IO.Path]::Combine($p,$part);if([IO.Directory]::Exists($p)){if((Get-Item -LiteralPath $p -Force).Attributes -band [IO.FileAttributes]::ReparsePoint){throw 'Link rejected'}}else{[void][IO.Directory]::CreateDirectory($p)}}\"");
    }else{add(&b,"set -eu; base=$(pwd -P); base=${base%/}; rel=");shell_quote(&b,name);add(&b,"; oldifs=$IFS; IFS=/; set -f; set -- $rel; IFS=$oldifs; for part do case \"$part\" in ''|.|..) exit 1;; esac; if [ -L \"./$part\" ]; then exit 1; fi; if [ ! -d \"./$part\" ]; then mkdir \"./$part\"; fi; cd -P \"./$part\"; case \"$(pwd -P)/\" in \"$base/\"*) ;; *) exit 1;; esac; done");}
    if(b.fail||!command_ok(exec_local(command,"Trobsidian: создать указанную папку внутри выбранной базы знаний."))){notify("Не удалось создать папку. Проверьте путь и разрешение console.");return;}
    char full[4096];if(full_path(full,name)){add_unique(dir_paths,&dir_count,MAX_DIRS,full);cp(chosen_dir,sizeof chosen_dir,full);infer_dirs();save_dirs();}revision++;notify("Папка создана.");}

static void export_doc(int htmlmode){if(!load_doc()){notify("Откройте исходный файл (до 512 КБ)");return;}char title[4096];B b=buf(title,sizeof title);const char*p=base(path);size_t n=len(p);if(!n)add(&b,"note");else{const char*dot=0;for(const char*q=p;*q;q++)if(*q=='.')dot=q;addn(&b,p,dot?(size_t)(dot-p):n);}if((htmlmode&&is_html)||(!htmlmode&&markdown_path(path)))add(&b,"-copy");const char*ext=htmlmode?".html":".md";add(&b,ext);if(htmlmode){if(is_html)prompt_create(title,ext,doc);else if(to_html(doc))prompt_create(title,ext,html);else notify("HTML слишком большой");}else{if(!is_html)prompt_create(title,ext,doc);else if(to_md(doc))prompt_create(title,ext,md);else notify("Markdown слишком большой");}}
static void web_preview(void){
 if(!load_doc()||!has_root||!markdown_path(path)||!relative(path)){notify("Откройте Markdown-заметку внутри базы знаний.");return;}
 if(!to_html(doc)){notify("HTML-предпросмотр слишком большой.");return;}
 char name[4096];B b=buf(name,sizeof name);const char*p=base(path),*dot=0;for(const char*q=p;*q;q++)if(*q=='.')dot=q;addn(&b,p,dot?(size_t)(dot-p):len(p));add(&b,"-preview.html");
 if(b.fail)return;prompt_create(name,".html",html);if(pending_create)pending_preview=1;
}
static int same_snapshot(void){uint64_t old=digest;if(!load_doc()||hash(doc)!=old||!eq(path,oldpath)||!eq(root,oldroot)){refresh();notify("Документ изменился. Повторите действие.");return 0;}return 1;}
static int open_path(const char*s){return call1("open_file","path",s)!=0;}
#include "note_links.h"
#include "knowledge.h"
static void action(const char*id,const char*value){unsigned pos=0;int k;
if(eq(id,"note_menu")||eq(id,"vault_menu")){
    char label[160];int side=eq(id,"vault_menu");
    if(!value||starts(value,"null")){open_menu(side);return;}
    if(!decode(value,label,sizeof label))return;const MenuItem*items=side?vault_actions:note_actions;
    size_t n=side?ITEMS(vault_actions):ITEMS(note_actions);
    for(size_t i=0;i<n;i++)if(eq(label,items[i].label)){
        action(items[i].id,0);return;
    }
    return;
}
if(eq(id,"web_preview")){web_preview();return;}
if(eq(id,"show_outline")){vault_context=0;outline_visible=1;show("vault");return;}
if(eq(id,"outline")){outline_visible=!outline_visible;refresh();return;}
if(eq(id,"note_links")){pick_note_link();return;}
if(eq(id,"note_context")){
    char choice[96];if(!decode(value,choice,sizeof choice))return;
    if(eq(choice,"Свойства"))vault_context=2;
    else if(eq(choice,"Обратные ссылки"))vault_context=1;
    else if(eq(choice,"Закладки"))vault_context=3;
    else return;
    load_doc();load_registry();vault_panel();return;
}
if(eq(id,"backlinks")||eq(id,"properties")||eq(id,"bookmarks")){
    vault_context=eq(id,"backlinks")?1:eq(id,"properties")?2:3;show("vault");return;
}
if(eq(id,"bookmark_toggle")){bookmark_toggle();return;}
if(eq(id,"vault_return")){vault_context=0;refresh();return;}
if((k=getid(id,"graph:",&pos))){if(k==1&&same_snapshot()&&pos<graph_files_n)
    open_reading(graph_files[pos].path);return;}
if((k=getid(id,"bookmark:",&pos))){if(k==1&&same_snapshot()){
    load_bookmarks();char target[4096];
    if(pos<bookmarks_n&&full_path(target,bookmarks[pos])&&call1("read_file","path",target))open_reading(target);
    else notify("Заметка закладки недоступна.");
}return;}
if((k=getid(id,"source-md:",&pos))||(k=getid(id,"source-html:",&pos))){
    if(k==1&&same_snapshot()&&(is_html==starts(id,"source-html:"))&&decode(value,tmp,sizeof tmp)){
        if(!eq(doc,tmp))replace_at(0,count,tmp);
    }
    return;
}
if(eq(id,"apply_hint"))return;
if(eq(id,"write")||eq(id,"native")){
    cancel_navigation();
    load_doc();
    if((has_doc||doc_too_large)&&*path&&has_root&&relative(path)){
        if(!may_reopen_active()){
            if(doc_too_large||(!is_html&&!markdown_path(path)))notify("Выберите уже открытую вкладку исходника рядом с Trobsidian.");
            else {mode=is_html?2:1;show("notes");}
            return;
        }
        if(restore_source_tab())return;
    }
    if(has_doc){mode=is_html?2:1;show("notes");}
    else notify("Сначала откройте заметку.");
    return;
}
if(eq(id,"vault_tree")){char picked[128];if(!decode(field(value,"id"),picked,sizeof picked))return;load_doc();if(!eq(root,tree_root))return;load_registry();unsigned index=0;if(starts(picked,"dir:")){for(unsigned i=0;i<dir_count;i++){char id[128];directory_id(id,dir_paths[i]);if(eq(picked,id)){cp(chosen_dir,sizeof chosen_dir,dir_paths[i]);break;}}return;}if(getid(picked,"open:",&index)==1&&index<note_count){if(!open_reading(note_paths[index]))notify("Заметка недоступна.");return;}return;}
if(eq(id,"scan_vault")){load_doc();load_registry();if(scan_vault()){remember();if(shown&1)notes_panel();if(shown&2)vault_panel();}return;}
if(eq(id,"new_vault")){choose_vault();return;}if(eq(id,"new_folder")){new_folder();return;}
if(eq(id,"quick")){quick_pick();return;}if(eq(id,"notes")||eq(id,"md")||eq(id,"html")){cancel_navigation();mode=eq(id,"notes")?3:eq(id,"md")?1:2;show("notes");}else if(eq(id,"vault")){vault_context=0;show("vault");}else if(eq(id,"refresh"))refresh();else if(eq(id,"export_md"))export_doc(0);else if(eq(id,"export_html"))export_doc(1);else if(eq(id,"new_note"))new_note();else if(eq(id,"open_md"))request_open();else if(eq(id,"choose_vault"))choose_vault();else{unsigned pos=0;int k=getid(id,"jump:",&pos);if(k==1&&same_snapshot()){
    MarkdownModel*m=model_for(&reading_model,doc);
    if(pos<m->headings_count)reveal_source_at(m->headings[pos].pos,1);
    return;
}if(k)return;k=getid(id,"open:",&pos);if(k==1&&same_snapshot()&&pos<note_count){if(!open_reading(note_paths[pos]))notify("Не удалось открыть заметку");}}}
__attribute__((export_name("trorpad_alloc"))) unsigned alloc(unsigned n){(void)n;return (unsigned)(uintptr_t)incoming;}
__attribute__((export_name("trorpad_free"))) void free_(unsigned p,unsigned n){(void)p;(void)n;}
__attribute__((export_name("trorpad_handle"))) uint64_t handle(unsigned p,unsigned n){
    if(n>=J)return 0;
    char*s=(char*)(uintptr_t)p;s[n]=0;
    char method[64],name[64],id[128];
    const char*params=field(s,"params");
    if(!decode(field(s,"method"),method,sizeof method))return 0;
    if(eq(method,"initialize")){
        api=num(field(params,"api"));mode=3;shown=revision=0;
        pending_create=pending_open=pending_quick=pending_preview=outline_visible=vault_context=0;
        registry_root[0]=oldroot[0]=oldpath[0]=graph_root[0]=bookmark_root[0]=0;graph_files_n=graph_edges_n=bookmarks_n=0;lookup_ready=0;digest=0;
        cancel_dialog();cancel_navigation();cancel_auto();source_target[0]=0;saw_active=0;return 0;
    }
    if(eq(method,"command")){
        if(decode(field(params,"id"),id,sizeof id)){cancel_dialog();cancel_auto();saw_active=1;action(id,0);}
        return 0;
    }
    if(!eq(method,"event")||!decode(field(params,"name"),name,sizeof name))return 0;
    if(eq(name,"panel_open")){
        if(decode(field(params,"panel"),id,sizeof id)){
            shown|=eq(id,"notes")?1:2;refresh();graph_feed(0);
        }
    }else if(eq(name,"answer")){
        char kind[32];
        const char*chosen=field(params,"value");
        if(!decode(field(params,"id"),id,sizeof id)||!take_dialog(id,kind)||!chosen||*chosen!='"')return 0;
        if(eq(kind,"note_menu")||eq(kind,"vault_menu"))action(kind,chosen);
        else if(eq(kind,"create_file"))create_answer(chosen);
        else if(eq(kind,"open_md_path"))open_answer(chosen);
        else if(eq(kind,"quick_note"))quick_answer(chosen);
        else if(eq(kind,"note_link"))note_link_answer(chosen);
        else if(eq(kind,"link_choice"))link_choice_answer(chosen);
        else if(eq(kind,"mkdir_path")){mkdir_answer(chosen);refresh();}
    }else if(eq(name,"panel")){
        if(decode(field(params,"id"),id,sizeof id)){cancel_dialog();cancel_auto();saw_active=1;action(id,field(params,"value"));}
    }else if(eq(name,"status")){
        cancel_dialog();cancel_navigation();cancel_auto();saw_active=1;show("notes");
    }else if(eq(name,"folder")){
        cancel_dialog();cancel_navigation();cancel_auto();source_target[0]=0;load_doc();graph_scope();vault_context=0;update(1);
    }else if(eq(name,"opened")||eq(name,"changed")||eq(name,"saved")||eq(name,"activeChanged")){
        if(shown&&!eq(name,"changed")){load_doc();load_registry();remember();graph_feed(eq(name,"saved")||eq(name,"opened"));}
        if((eq(name,"opened")||eq(name,"activeChanged"))&&finish_reading_navigation(name)){
            cancel_auto();source_target[0]=0;saw_active=1;return 0;
        }
        if(eq(name,"opened")||eq(name,"activeChanged")){
            load_doc();
            if(eq(name,"opened"))track_opened_for_reading();
            else if(activate_opened_reading())return 0;
        }
        if(eq(name,"opened")&&shown&&markdown_path(path)){mode=3;update(1);}
        else if(shown)update(0);
        else if(!eq(name,"changed")){load_doc();load_registry();remember();status();}
    }
    return 0;
}
