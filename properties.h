/* Conservative read-only front matter subset. Unsupported YAML stays visible
   as source-derived content, never silently rewritten or removed. */
#define MAX_PROPERTIES 48
typedef struct { char key[96], value[512]; } NoteProperty;
static const char* property_line_end(const char*s){while(*s&&*s!='\n'&&*s!='\r')s++;return s;}
static const char* property_next(const char*s){if(*s=='\r')s++;if(*s=='\n')s++;return s;}
static int marker_(const char*a,const char*b,const char*marker){return b-a==3&&starts(a,marker);}
static const char* properties_parse(const char*s,NoteProperty*a,unsigned*count){
    *count=0;
    const char*first=starts(s,"\xef\xbb\xbf")?s+3:s;
    const char*e=property_line_end(first);
    if(!marker_(first,e,"---")||!*e)return s;
    const char*p=property_next(e);
    unsigned n=0;
    while(*p&&p-s<16384){
        e=property_line_end(p);
        if(marker_(p,e,"---")||marker_(p,e,"...")){
            if(!n)return s;*count=n;return property_next(e);
        }
        if(e==p||*p=='#'){p=property_next(e);continue;}
        if(ws(*p)||n>=MAX_PROPERTIES)return s;
        const char*colon=p;
        while(colon<e&&*colon!=':')colon++;
        if(colon==p||colon==e||colon-p>=96||colon+1==e||!(colon[1]==' '||colon[1]=='\t'))return s;
        for(const char*k=p;k<colon;k++){
            unsigned char c=*k;
            if(c<128&& !((c>='a'&&c<='z')||(c>='A'&&c<='Z')||(c>='0'&&c<='9')||c=='_'||c=='-'||c==' '))return s;
        }
        const char*v=colon+1;while(v<e&&(*v==' '||*v=='\t'))v++;
        if(v==e||e-v>=512||*v=='>'||*v=='|'||*v=='&'||*v=='*'||*v=='!'||*v=='{')return s;
        const char*z=e;while(z>v&&(z[-1]==' '||z[-1]=='\t'))z--;
        cut(a[n].key,sizeof a[n].key,p,colon);cut(a[n].value,sizeof a[n].value,v,z);n++;
        p=property_next(e);
    }
    return s;
}
