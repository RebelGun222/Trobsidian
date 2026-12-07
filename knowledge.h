/* A bounded in-memory backlink index. Only opened/saved notes are read, one
   at a time; querying backlinks never triggers a full vault scan. */
#define GRAPH_FILES 2048
#define GRAPH_EDGES 4096
#define BOOKMARKS 128
typedef struct { char path[2048]; uint64_t digest; int indexed; } GraphFile;
typedef struct { unsigned source; NoteRef ref; } GraphEdge;
static GraphFile graph_files[GRAPH_FILES];
static GraphEdge graph_edges[GRAPH_EDGES];
static MarkdownModel indexed_model;
static unsigned graph_files_n, graph_edges_n;
static char graph_root[4096];
static int graph_limited;
static char bookmark_root[4096], bookmarks[BOOKMARKS][4096];
static unsigned bookmarks_n;

static void graph_scope(void){
    if(eq(root,graph_root))return;
    cp(graph_root,sizeof graph_root,root);graph_files_n=graph_edges_n=0;graph_limited=0;
}

static void graph_feed(int saved){
    graph_scope();
    if(!has_doc||is_html||!has_root||!relative(path)||!markdown_path(path))return;
    unsigned src=0;
    while(src<graph_files_n&&!same_path(graph_files[src].path,path))src++;
    if(src<graph_files_n&&!saved)return;
    if(src>=GRAPH_FILES||len(path)>=sizeof graph_files[0].path){graph_limited=1;return;}
    const char*v=call1("read_file","path",path);
    if(!decode(v,idxbuf,sizeof idxbuf)){graph_limited=1;return;}
    uint64_t h=hash(idxbuf);
    if(src<graph_files_n&&graph_files[src].indexed&&graph_files[src].digest==h)return;
    if(src==graph_files_n)graph_files_n++;
    cp(graph_files[src].path,sizeof graph_files[src].path,path);
    graph_files[src].digest=h;
    MarkdownModel*m=model_for(&indexed_model,idxbuf);
    graph_files[src].indexed=!m->failed;
    if(m->failed||m->refs_limited)graph_limited=1;
    unsigned keep=0;
    for(unsigned i=0;i<graph_edges_n;i++)if(graph_edges[i].source!=src){
        if(keep!=i)graph_edges[keep]=graph_edges[i];keep++;
    }
    graph_edges_n=keep;
    for(unsigned i=0;i<m->refs_count;i++){
        LinkParts ref;if(!split_ref(&m->refs[i],&ref)||!*ref.path)continue;
        if(graph_edges_n==GRAPH_EDGES){graph_limited=1;break;}
        graph_edges[graph_edges_n++]=(GraphEdge){.source=src,.ref=m->refs[i]};
    }
}

#define LOOKUP_SLOTS 16384
typedef struct { uint64_t hash; unsigned entry; unsigned char kind, occupied, ambiguous; } LookupSlot;
static LookupSlot lookup[LOOKUP_SLOTS];
static uint64_t lookup_digest;
static int lookup_ready;
static char lookup_root[4096];
static size_t lookup_key(const char*entry,unsigned kind,const char**start){
    const char*p=(kind&2)?base(entry):entry;
    size_t n=len(p);
    if(kind&1){
        const char*dot=0;
        for(const char*s=p;*s;s++)if(*s=='.')dot=s;
        if(dot)n=(size_t)(dot-p);
    }
    *start=p;return n;
}
static uint64_t lookup_hash(const char*p,size_t n,unsigned kind){
    uint64_t h=UINT64_C(14695981039346656037)^kind;
    if(windows_root()){
        const char*e=p+n;while(p<e)h=(h^win_next(&p,e))*UINT64_C(1099511628211);
    }else for(size_t i=0;i<n;i++)h=(h^(unsigned char)p[i])*UINT64_C(1099511628211);
    return h;
}
static int lookup_equal(const char*a,size_t an,const char*b,size_t bn){
    return path_part_equal(a,an,b,bn,windows_root());
}
static LookupSlot* find_lookup(const char*s,size_t n,unsigned kind){
    uint64_t h=lookup_hash(s,n,kind);
    for(unsigned i=0;i<LOOKUP_SLOTS;i++){
        LookupSlot*l=&lookup[(h+i)&(LOOKUP_SLOTS-1)];
        if(!l->occupied){l->hash=h;l->kind=kind;return l;}
        if(l->hash==h&&l->kind==kind){
            const char*r=relative(note_paths[l->entry]),*p;
            if(r){size_t z=lookup_key(r,kind,&p);if(lookup_equal(s,n,p,z))return l;}
        }
    }
    return 0;
}
static void prepare_lookup(void){
    uint64_t d=UINT64_C(14695981039346656037);
    for(unsigned i=0;i<note_count;i++)d=(d^hash(note_paths[i]))*UINT64_C(1099511628211);
    if(lookup_ready&&eq(root,lookup_root)&&d==lookup_digest)return;
    cp(lookup_root,sizeof lookup_root,root);lookup_digest=d;lookup_ready=1;
    memset(lookup,0,sizeof lookup);
    for(unsigned i=0;i<note_count;i++){
        const char*r=relative(note_paths[i]);
        if(r)for(unsigned kind=0;kind<4;kind++){
            const char*s;size_t n=lookup_key(r,kind,&s);LookupSlot*l=find_lookup(s,n,kind);
            if(!l)continue;
            if(l->occupied)l->ambiguous=1;
            else {l->occupied=1;l->entry=i;}
        }
    }
}
static int reference_to(const char*from,const NoteRef*r,const char*target){
    LinkParts ref;
    if(!split_ref(r,&ref)||!*ref.path)return 0;
    const char*relative_source=relative(from),*relative_dest=relative(target);
    if(!relative_source||!relative_dest)return 0;
    char prefix[4096]="", normalized[4096];
    int qualified=find(ref.path,"/")!=0;
    if(!r->wiki||!qualified){
        size_t n=(size_t)(base(relative_source)-relative_source);
        for(size_t j=0;j<n;j++)prefix[j]=sep(relative_source[j])?'/':relative_source[j];
        prefix[n]=0;
    }
    if(!normalize_note_path(normalized,prefix,ref.path))return 0;
    int exact=markdown_path(normalized);
    LookupSlot*l=find_lookup(normalized,len(normalized),exact?0:1);
    if(l&&l->occupied)return !l->ambiguous&&same_path(note_paths[l->entry],target);
    if(!r->wiki||qualified)return 0;
    l=find_lookup(ref.path,len(ref.path),exact?2:3);
    return l&&l->occupied&&!l->ambiguous&&same_path(note_paths[l->entry],target);
}
static void backlinks_content(B*b){
    graph_scope();
    textnode(b,"heading","Обратные ссылки");
    muted(b,graph_limited?"Частичный индекс: достигнут лимит или файл недоступен.":"Индекс открытых и сохранённых заметок в этой сессии.");
    if(!has_doc||!markdown_path(path)||!relative(path)){muted(b,"Откройте заметку внутри проекта.");return;}
    prepare_lookup();
    unsigned shown_files=0;
    unsigned char seen[GRAPH_FILES]={0};
    for(unsigned i=0;i<graph_edges_n&&shown_files<100;i++){
        unsigned src=graph_edges[i].source;
        const char*from=graph_files[src].path;
        if(seen[src]||same_path(from,path)||!reference_to(from,&graph_edges[i].ref,path))continue;
        seen[src]=1;shown_files++;
        char id[128];makeid(id,"graph:",src);
        button(b,id,relative(from),0);
        if(*graph_edges[i].ref.label)muted(b,graph_edges[i].ref.label);
    }
    if(!shown_files)muted(b,"В известном индексе связанных упоминаний нет.");
    if(shown_files==100)muted(b,"Показаны первые 100 заметок.");
}

static int bookmark_key(char*out){
    if(!has_root)return 0;
    B b=buf(out,4120);add(&b,"bookmarks:");add(&b,root);return !b.fail;
}
static void load_bookmarks(void){
    if(eq(root,bookmark_root))return;
    cp(bookmark_root,sizeof bookmark_root,root);bookmarks_n=0;
    char key[4120];if(!bookmark_key(key))return;
    const char*v=call1("storage_get","key",key);
    if(!v||*v!='[')return;
    v=skip(v+1);
    while(*v=='"'&&bookmarks_n<BOOKMARKS){
        if(decode(v,bookmarks[bookmarks_n],4096)&&valid_rel(bookmarks[bookmarks_n])&&markdown_path(bookmarks[bookmarks_n]))bookmarks_n++;
        v=skip(endstr(v));if(*v!=',')break;v=skip(v+1);
    }
}
static void bookmark_toggle(void){
    load_doc();load_bookmarks();
    const char*r=has_root?relative(path):0;char name[4096];
    if(!r||!markdown_path(path)){notify("Закладки доступны для заметок внутри базы.");return;}
    size_t i=0;
    for(;r[i]&&i+1<sizeof name;i++)name[i]=sep(r[i])?'/':r[i];
    name[i]=0;if(!valid_rel(name))return;
    unsigned slot=0;while(slot<bookmarks_n&&!same_path(bookmarks[slot],name))slot++;
    int added=slot==bookmarks_n;
    if(added){
        if(bookmarks_n==BOOKMARKS){notify("Список закладок заполнен.");return;}
        cp(bookmarks[bookmarks_n++],4096,name);
    }else{
        while(slot+1<bookmarks_n){cp(bookmarks[slot],4096,bookmarks[slot+1]);slot++;}
        bookmarks_n--;
    }
    char key[4120];if(!bookmark_key(key))return;
    B b=req("storage_set");add(&b,"\"key\":");quote(&b,key);add(&b,",\"value\":[");
    for(unsigned j=0;j<bookmarks_n;j++){if(j)putc_(&b,',');quote(&b,bookmarks[j]);}
    putc_(&b,']');
    if(send(&b))notify(added?"Закладка добавлена.":"Закладка удалена.");
    else {bookmark_root[0]=0;notify("Не удалось сохранить закладки.");}
    if(shown&2)vault_panel();
}
static void context_content(B*b){
    button(b,"vault_return","← Файлы",0);
    if(vault_context==1){backlinks_content(b);return;}
    if(vault_context==2){
        textnode(b,"heading","Свойства заметки");
        if(has_doc&&!is_html){
            MarkdownModel*m=model_for(&reading_model,doc);
            if(m->properties_count){
                for(unsigned i=0;i<m->properties_count;i++){
                    styled_text(b,m->properties[i].key,1,0);textnode(b,"text",m->properties[i].value);
                }
                return;
            }
        }
        muted(b,"Нет поддерживаемых свойств. Сложный YAML остаётся в исходнике.");
        return;
    }
    textnode(b,"heading","Закладки");load_bookmarks();
    if(has_doc&&has_root&&relative(path)&&markdown_path(path))button(b,"bookmark_toggle","Добавить / убрать текущую",0);
    if(!bookmarks_n)muted(b,"Пока нет закладок. Добавьте заметку через «Ещё…».");
    for(unsigned i=0;i<bookmarks_n;i++){char id[128];makeid(id,"bookmark:",i);button(b,id,bookmarks[i],0);}
}
