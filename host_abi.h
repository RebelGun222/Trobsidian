/* Internal WASM host transport and bounded JSON helpers. */
__attribute__((import_module("trorpad"),import_name("call"))) extern unsigned host_call(const char*,unsigned);
__attribute__((import_module("trorpad"),import_name("take"))) extern void host_take(char*);
static char incoming[J], reply[J], request[J];
static size_t len(const char*s){size_t n=0;while(s[n])n++;return n;}
void *memcpy(void*d,const void*s,size_t n){char*a=d;const char*b=s;for(size_t i=0;i<n;i++)a[i]=b[i];return d;}
void *memset(void*d,int v,size_t n){char*a=d;for(size_t i=0;i<n;i++)a[i]=(char)v;return d;}
static int eq(const char*a,const char*b){while(*a&&*a==*b)a++,b++;return *a==*b;}
static int starts(const char*a,const char*b){while(*b)if(*a++!=*b++)return 0;return 1;}
static int ends(const char*a,const char*b){size_t x=len(a),y=len(b);return x>=y&&eq(a+x-y,b);}
static const char* find(const char*a,const char*b){if(!*b)return a;for(;*a;a++)if(starts(a,b))return a;return 0;}
static void cp(char*d,size_t cap,const char*s){size_t n=len(s);if(n>=cap)n=cap-1;memcpy(d,s,n);d[n]=0;}
static void cut(char*d,size_t cap,const char*a,const char*b){size_t n=b-a;if(n>=cap)n=cap-1;memcpy(d,a,n);d[n]=0;}
static int ws(char c){return c==' '||c=='\t'||c=='\n'||c=='\r';}
static const char* skip(const char*s){while(ws(*s))s++;return s;}
static unsigned num(const char*s){unsigned x=0;if(!s)return 0;while(*s>='0'&&*s<='9'){x=x*10+*s++-'0';}return x;}
typedef struct{char*s;size_t n,cap;int fail;} B;
static B buf(char*s,size_t cap){s[0]=0;return(B){s,0,cap,0};}
static void putc_(B*b,char c){if(b->n+1>=b->cap){b->fail=1;return;}b->s[b->n++]=c;b->s[b->n]=0;}
static void addn(B*b,const char*s,size_t n){if(n>=b->cap-b->n){b->fail=1;return;}memcpy(b->s+b->n,s,n);b->n+=n;b->s[b->n]=0;}
static void add(B*b,const char*s){addn(b,s,len(s));}
static void number(B*b,unsigned n){char a[16];int i=0;do{a[i++]='0'+n%10;n/=10;}while(n);while(i)putc_(b,a[--i]);}
static void quote(B*b,const char*s){
    putc_(b,'"');
    while(*s&&!b->fail){
        const char *from=s;
        while((unsigned char)*s>=32&&*s!='"'&&*s!='\\')s++;
        addn(b,from,(size_t)(s-from));
        if(!*s||b->fail)break;
        unsigned char c=(unsigned char)*s++;
        if(c=='"'||c=='\\'){putc_(b,'\\');putc_(b,c);}
        else if(c=='\n')add(b,"\\n");
        else if(c=='\r')add(b,"\\r");
        else if(c=='\t')add(b,"\\t");
        else{
            const char*h="0123456789abcdef";
            add(b,"\\u00");putc_(b,h[c>>4]);putc_(b,h[c&15]);
        }
    }
    putc_(b,'"');
}
static const char* endstr(const char*s){if(*s!='"')return s;s++;while(*s&&*s!='"'){if(*s=='\\'&&s[1])s++;s++;}return *s?s+1:s;}
static const char* endval(const char*s){s=skip(s);if(*s=='"')return endstr(s);if(*s=='{'||*s=='['){int depth=1;s++;while(*s&&depth){if(*s=='"'){s=endstr(s);continue;}if(*s=='{'||*s=='[')depth++;if(*s=='}'||*s==']')depth--;s++;}return s;}while(*s&&!ws(*s)&&*s!=','&&*s!='}'&&*s!=']')s++;return s;}
static const char* field(const char*s,const char*k){if(!s)return 0;s=skip(s);if(*s++!='{')return 0;while(1){s=skip(s);if(*s!='"')return 0;const char*e=endstr(s);int match=(size_t)(e-s)==len(k)+2;for(size_t i=0;match&&k[i];i++)if(s[i+1]!=k[i])match=0;s=skip(e);if(*s++!=':')return 0;s=skip(s);if(match)return s;s=skip(endval(s));if(*s++!=',')return 0;}}
static unsigned hex(char c){if(c>='0'&&c<='9')return c-'0';if(c>='a'&&c<='f')return c-'a'+10;if(c>='A'&&c<='F')return c-'A'+10;return 0;}
static void utf(B*b,unsigned c){if(c<128)putc_(b,c);else if(c<2048){putc_(b,192|(c>>6));putc_(b,128|(c&63));}else if(c<65536){putc_(b,224|(c>>12));putc_(b,128|((c>>6)&63));putc_(b,128|(c&63));}else{putc_(b,240|(c>>18));putc_(b,128|((c>>12)&63));putc_(b,128|((c>>6)&63));putc_(b,128|(c&63));}}
static int decode(const char*s,char*d,size_t cap){
    B b=buf(d,cap);
    if(!s||*s++!='"')return 0;
    while(*s&&*s!='"'){
        if(*s!='\\'){
            const char *from=s;
            do { s++; } while(*s&&*s!='"'&&*s!='\\');
            addn(&b,from,(size_t)(s-from));
            if(b.fail)return 0;
            continue;
        }
        s++;
        unsigned c=(unsigned char)*s;
        if(!c)return 0;
        s++;
        if(c=='n'||c=='r'){
            /* Batch JSON escaped line endings without changing the note bytes. */
            const char *run=s-2;
            char byte=c=='n'?'\n':'\r';
            unsigned other=c=='n'?'r':'n';
            if(s[0]=='\\'&&s[1]==other){
                s+=2;
                while(s[0]=='\\'&&s[1]==c&&s[2]=='\\'&&s[3]==other)s+=4;
                size_t count=(size_t)(s-run)/2;
                if(count>=b.cap-b.n)return 0;
                char next=other=='n'?'\n':'\r';
                char *out=b.s+b.n;
                for(size_t i=0;i<count;i+=2){out[i]=byte;out[i+1]=next;}
                b.n+=count;
            }else{
                while(s[0]=='\\'&&s[1]==c)s+=2;
                size_t count=(size_t)(s-run)/2;
                if(count>=b.cap-b.n)return 0;
                memset(b.s+b.n,byte,count);
                b.n+=count;
            }
            b.s[b.n]=0;
            continue;
        }
        if(c=='t')c='\t';
        else if(c=='b')c=8;
        else if(c=='f')c=12;
        else if(c=='u'){
            if(!s[0]||!s[1]||!s[2]||!s[3])return 0;
            c=0;
            for(int i=0;i<4;i++)c=c*16+hex(*s++);
            if(c>=0xd800&&c<=0xdbff&&starts(s,"\\u")&&s[2]&&s[3]&&s[4]&&s[5]){
                s+=2;
                unsigned lo=0;
                for(int i=0;i<4;i++)lo=lo*16+hex(*s++);
                if(lo>=0xdc00&&lo<=0xdfff)c=0x10000+((c-0xd800)<<10)+lo-0xdc00;
            }
            if(!c||(c>=0xd800&&c<=0xdfff))c=0xfffd;
            utf(&b,c);
            if(b.fail)return 0;
            continue;
        }
        putc_(&b,c);
        if(b.fail)return 0;
    }
    return *s=='"';
}
static B req(const char*m){B b=buf(request,J);add(&b,"{\"method\":");quote(&b,m);add(&b,",\"params\":{");return b;}
static const char* send(B*b){add(b,"}}");if(b->fail)return 0;unsigned n=host_call(b->s,b->n);if(n>=J)return 0;host_take(reply);reply[n]=0;return field(reply,"ok");}
static const char* call0(const char*m){B b=req(m);return send(&b);}
static const char* call1(const char*m,const char*k,const char*v){B b=req(m);quote(&b,k);putc_(&b,':');quote(&b,v);return send(&b);}
static void notify(const char*s){call1("notify","text",s);}
