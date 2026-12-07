/* Explicit, vault-relative link resolution. Never infer a different directory
   for a path-qualified reference. The host still checks confinement. */
typedef struct { char path[2048], fragment[1024]; } LinkParts;
static unsigned link_items[NOTE_REFS], link_count, link_revision;
#define LINK_CHOICES 64
static char link_choices[LINK_CHOICES][4096], choice_fragment[1024];
static unsigned choice_count;
static void ask_link_choice(const char*fragment,unsigned count){
    choice_count=count;cp(choice_fragment,sizeof choice_fragment,fragment);
    B b=begin_dialog("pick","link_choice",1);
    add(&b,",\"title\":\"Уточните путь к заметке\",\"items\":[");
    for(unsigned i=0;i<count;i++){char label[4096];quick_label(label,link_choices[i]);if(i)putc_(&b,',');quote(&b,label);}
    putc_(&b,']');send(&b);
}
static void link_choice_answer(const char*v){
    char selection[4096];if(!decode(v,selection,sizeof selection))return;
    for(unsigned i=0;i<choice_count;i++){
        char label[4096];quick_label(label,link_choices[i]);
        if(eq(selection,label)){
            if(!call1("read_file","path",link_choices[i])||!open_reading_to(link_choices[i],choice_fragment))
                notify("Заметка недоступна.");
            return;
        }
    }
}

static int hexchar(char c){return (c>='0'&&c<='9')||(c>='a'&&c<='f')||(c>='A'&&c<='F');}

static int link_piece(char*out,size_t cap,const char*s,const char*e,int decode_percent){
    B b=buf(out,cap);
    while(s<e){
        unsigned char c=*s++;
        if(decode_percent&&c=='%'&&e-s>=2&&hexchar(s[0])&&hexchar(s[1])){
            c=(unsigned char)(hex(s[0])*16+hex(s[1]));s+=2;
        }
        if(c<32||c==127||c=='\\'||c==':')return 0;
        putc_(&b,c);
    }
    if(b.fail)return 0;
    const char*p=b.s,*end=p+b.n;
    while(p<end)if(utf8_next(&p,end)>0x10ffff)return 0;
    return 1;
}

static int split_ref(const NoteRef*r,LinkParts*out){
    const char*a=r->target,*e=a+len(a),*frag=a;
    if(*a=='/'||*a=='\\')return 0;
    while(frag<e&&*frag!='#')frag++;
    if(!link_piece(out->path,sizeof out->path,a,frag,!r->wiki)||sep(*out->path))return 0;
    out->fragment[0]=0;
    if(frag<e&&!link_piece(out->fragment,sizeof out->fragment,frag+1,e,!r->wiki))return 0;
    return *out->path||*out->fragment;
}

static int normalize_note_path(char*out,const char*prefix,const char*name){
    B text=buf(out,4096);
    for(int part=0;part<2;part++){
        const char*s=part?name:prefix;
        while(*s){
            const char*p=s;while(*p&&*p!='/')p++;
            size_t n=p-s;
            if(n==2&&s[0]=='.'&&s[1]=='.'){
                if(!text.n)return 0;
                while(text.n&&text.s[text.n-1]!='/')text.n--;
                if(text.n)text.n--;
                text.s[text.n]=0;
            }else if(n&&!(n==1&&s[0]=='.')){
                if(text.n)putc_(&text,'/');
                addn(&text,s,n);
            }
            s=*p?p+1:p;
        }
    }
    return !text.fail&&valid_rel(out);
}

static int candidate_path(char*out,const char*base_path,int suffix){
    char rel[4096];B b=buf(rel,sizeof rel);add(&b,base_path);
    if(suffix>0)add(&b,suffix==1?".md":".markdown");
    return !b.fail&&markdown_path(rel)&&full_path(out,rel)&&call1("read_file","path",out);
}

static int matches_note_name(const char*path,const char*name){
    if(same_path(base(path),name))return 1;
    if(markdown_path(name))return 0;
    const char*s=base(path),*dot=0;
    for(const char*p=s;*p;p++)if(*p=='.')dot=p;
    if(!dot||dot-s>=4096)return 0;
    char stem[4096];cut(stem,sizeof stem,s,dot);return same_path(stem,name);
}

static void choose_resolved_link(const NoteRef*r){
    LinkParts ref;
    if(!has_root||!split_ref(r,&ref)){notify("Ссылка не ведёт к локальной заметке.");return;}
    if(!*ref.path){if(!jump_fragment(ref.fragment,1)&&ref.fragment[0]=='^')notify("Переходы к блокам пока не поддерживаются.");return;}
    if(ref.fragment[0]=='^'){notify("Переходы к блокам пока не поддерживаются.");return;}
    char prefix[4096]="", normalized[4096], a[4096],b[4096];
    const char*rel=relative(path);
    if(rel){
        size_t n=(size_t)(base(rel)-rel);
        for(size_t j=0;j<n;j++)prefix[j]=sep(rel[j])?'/':rel[j];
        prefix[n]=0;
    }
    int qualified=find(ref.path,"/")!=0;
    if(r->wiki&&qualified)prefix[0]=0;
    if(!normalize_note_path(normalized,prefix,ref.path)){notify("Путь ссылки выходит за границы базы.");return;}
    int exact=markdown_path(normalized);
    int a_ok=candidate_path(a,normalized,exact?0:1);
    int b_ok=!exact&&candidate_path(b,normalized,2);
    if(a_ok+b_ok==1){
        if(!open_reading_to(a_ok?a:b,ref.fragment))notify("Не удалось открыть заметку.");
        return;
    }
    if(a_ok&&b_ok){cp(link_choices[0],4096,a);cp(link_choices[1],4096,b);ask_link_choice(ref.fragment,2);return;}
    if(!r->wiki||qualified){notify("Заметка по этому пути не найдена.");return;}
    load_registry();
    unsigned found=0;
    for(unsigned i=0;i<note_count&&found<LINK_CHOICES;i++)if(matches_note_name(note_paths[i],ref.path)){
        cp(link_choices[found++],4096,note_paths[i]);
    }
    if(found==1&&open_reading_to(link_choices[0],ref.fragment))return;
    if(found>1){ask_link_choice(ref.fragment,found);return;}
    notify("Заметка не найдена в известном индексе.");
}

static void link_label(char*out,const NoteRef*r,unsigned id){
    B b=buf(out,1500);
    number(&b,id+1);add(&b,". ");
    if(*r->label&&!eq(r->label,r->target)){add(&b,r->label);add(&b," → ");}
    add(&b,r->target);
}

static void pick_note_link(void){
    link_count=0;update(0);
    if(!has_doc||is_html)return;
    MarkdownModel*m=model_for(&reading_model,doc);
    for(unsigned i=0;i<m->refs_count;i++){LinkParts parts;if(split_ref(&m->refs[i],&parts))link_items[link_count++]=i;}
    if(!link_count){notify("В заметке нет доступных локальных ссылок.");return;}
    B b=begin_dialog("pick","note_link",1);
    add(&b,",\"title\":");quote(&b,m->refs_limited?"Локальные ссылки · частичный список":"Локальные ссылки");
    add(&b,",\"items\":[");
    for(unsigned i=0;i<link_count;i++){char label[1500];link_label(label,&m->refs[link_items[i]],i);if(i)putc_(&b,',');quote(&b,label);}
    putc_(&b,']');link_revision=revision;send(&b);
}

static void note_link_answer(const char*v){
    char picked[1500];
    if(link_revision!=revision||!decode(v,picked,sizeof picked)||!same_snapshot())return;
    MarkdownModel*m=model_for(&reading_model,doc);
    for(unsigned i=0;i<link_count;i++){
        unsigned id=link_items[i];
        if(id>=m->refs_count)continue;
        char label[1500];link_label(label,&m->refs[id],i);
        if(eq(picked,label)){choose_resolved_link(&m->refs[id]);return;}
    }
}
