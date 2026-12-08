/* Native, read-only projection of MD4C events onto TrorPad API 8 widgets. */
#include "properties.h"
#define NOTE_HEADINGS 512
#define NOTE_REFS 256
typedef struct { char title[512]; unsigned level, pos; } NoteHeading;
typedef struct { char target[1024], label[384]; int wiki; } NoteRef;
typedef struct {
    char widget[4*N];
    NoteHeading headings[NOTE_HEADINGS];
    NoteRef refs[NOTE_REFS];
    NoteProperty properties[MAX_PROPERTIES];
    uint64_t digest;
    size_t size;
    unsigned headings_count, refs_count, properties_count;
    int valid, failed, headings_limited, refs_limited;
} MarkdownModel;
static MarkdownModel reading_model;

static void copy_utf8(char*out,size_t cap,const char*s,size_t n){
    if(n>=cap){
        n=cap-1;
        while(n&&((unsigned char)s[n]&192)==128)n--;
    }
    memcpy(out,s,n);out[n]=0;
}
typedef struct {
    B *ui;
    B text, ref_label;
    MarkdownModel *model;
    const char*source;
    size_t source_len, base_byte, heading_byte, position_byte;
    unsigned position_chars, image_depth;
    int ref_index;
    unsigned depth, quotes, level, blocks, table_id, rows;
    unsigned next[32], ordered[32];
    int item, task, table, cell, kind;
} Reading;

static void gap(B *ui, unsigned px) {
    child(ui); add(ui,"{\"type\":\"space\",\"size\":"); number(ui,px); putc_(ui,'}');
}

static void styled_text(B *ui, const char *s, int strong, int small) {
    child(ui); add(ui,"{\"type\":\"text\",\"text\":"); quote(ui,s);
    if(strong) add(ui,",\"strong\":true");
    if(small) add(ui,",\"small\":true");
    putc_(ui,'}');
}

static unsigned reading_position(Reading*r,size_t offset){
    if(offset<r->position_byte){r->position_byte=0;r->position_chars=0;}
    r->position_chars+=chars(r->source+r->position_byte,offset-r->position_byte);
    r->position_byte=offset;
    return r->position_chars;
}
/* A 1-based index into this exact parsed model, never a global link ID.
 * Keep duplicate labels distinct and leave overflow headings readable. */
static unsigned remember_heading(Reading*r){
    MarkdownModel*m=r->model;
    if(m->headings_count>=NOTE_HEADINGS){m->headings_limited=1;return 0;}
    if(r->heading_byte>r->source_len)return 0;
    size_t a=r->heading_byte;
    while(a&&r->source[a-1]!='\n'&&r->source[a-1]!='\r')a--;
    NoteHeading*h=&m->headings[m->headings_count++];
    h->level=r->level;h->pos=reading_position(r,a);
    copy_utf8(h->title,sizeof h->title,r->text.s,r->text.n);
    return m->headings_count;
}
static void reading_heading(Reading*r,unsigned anchor){
    B*ui=r->ui;
    child(ui);add(ui,r->level<=2?"{\"type\":\"heading\"":"{\"type\":\"text\",\"strong\":true");
    add(ui,",\"text\":");quote(ui,r->text.s);
    if(r->level>=5)add(ui,",\"small\":true");
    if(anchor){
        add(ui,",\"workspace_anchor\":");number(ui,anchor);
        add(ui,",\"workspace_anchor_level\":");number(ui,r->level);
    }
    putc_(ui,'}');
}
static void reading_flush(Reading *r) {
    if(!r->text.n) return;
    if(r->cell) {
        child(r->ui); quote(r->ui,r->text.s);
    } else {
        if(r->level) {
            unsigned anchor=remember_heading(r);
            if(r->blocks) gap(r->ui,r->level==1?16:r->level==2?12:8);
            reading_heading(r,anchor);
            gap(r->ui,4);
        } else if(r->kind==MD_BLOCK_CODE) {
            if(r->text.s[r->text.n-1]=='\n') r->text.s[--r->text.n]=0;
            textnode(r->ui,"code",r->text.s);
            gap(r->ui,6);
        } else {
            textnode(r->ui,"text",r->text.s);
            if(!r->depth) gap(r->ui,r->quotes?4:8);
        }
        r->blocks++;
    }
    r->text=buf(linebuf,sizeof linebuf);
}

static void reading_prefix(Reading *r) {
    if(r->text.n || r->cell || r->level) return;
    for(unsigned i=0;i<r->quotes && i<6;i++) add(&r->text,"› ");
    if(r->item) {
        for(unsigned i=1;i<r->depth && i<=8;i++) add(&r->text,"  ");
        if(r->task) add(&r->text,r->task==' '?"[ ] ":"[x] ");
        else if(r->depth && r->depth<=32 && r->ordered[r->depth-1]) {
            number(&r->text,r->next[r->depth-1]); add(&r->text,". ");
        } else add(&r->text,r->depth>1?"◦ ":"• ");
        r->item=0;
    } else if(r->depth) {
        for(unsigned i=0;i<r->depth && i<=8;i++) add(&r->text,"  ");
    }
}

static int reading_enter(MD_BLOCKTYPE type, void *details, void *user) {
    Reading *r=user; B *ui=r->ui;
    switch(type) {
        case MD_BLOCK_QUOTE: reading_flush(r); r->quotes++; break;
        case MD_BLOCK_H: {
            const MD_BLOCK_H_DETAIL *h=details;
            reading_flush(r);r->level=h->level;r->heading_byte=r->base_byte+h->content_offset;
            break;
        }
        case MD_BLOCK_CODE: reading_flush(r); r->kind=type; break;
        case MD_BLOCK_HR: reading_flush(r); rule(ui); gap(ui,5); r->blocks++; break;
        case MD_BLOCK_OL: case MD_BLOCK_UL:
            reading_flush(r);
            if(r->depth<32) {
                r->ordered[r->depth]=type==MD_BLOCK_OL;
                r->next[r->depth]=type==MD_BLOCK_OL?((MD_BLOCK_OL_DETAIL*)details)->start-1u:0;
            }
            r->depth++;
            break;
        case MD_BLOCK_LI: {
            reading_flush(r);
            MD_BLOCK_LI_DETAIL *li=details;
            r->item=1; r->task=li->is_task?li->task_mark:0;
            if(r->depth&&r->depth<=32) r->next[r->depth-1]++;
            break;
        }
        case MD_BLOCK_TABLE: {
            reading_flush(r);
            r->table=1; r->rows=0;
            unsigned h=((MD_BLOCK_TABLE_DETAIL*)details)->body_row_count;
            child(ui); add(ui,"{\"type\":\"table\",\"id\":\"reading-table:");
            number(ui,r->table_id++); add(ui,"\",\"height\":"); number(ui,34+25*(h>10?10:h));
            add(ui,",\"columns\":[");
            break;
        }
        case MD_BLOCK_TBODY: add(ui,"],\"rows\":["); r->table=2; break;
        case MD_BLOCK_TR: if(r->table==2) { if(r->rows++) putc_(ui,','); putc_(ui,'['); } break;
        case MD_BLOCK_TH: case MD_BLOCK_TD:
            r->cell=1; r->text=buf(linebuf,sizeof linebuf); break;
        default: break;
    }
    return ui->fail || r->text.fail;
}

static int reading_leave(MD_BLOCKTYPE type, void *details, void *user) {
    (void)details;
    Reading *r=user; B *ui=r->ui;
    switch(type) {
        case MD_BLOCK_DOC: case MD_BLOCK_P: reading_flush(r); break;
        case MD_BLOCK_LI: reading_flush(r); r->item=0; break;
        case MD_BLOCK_UL: case MD_BLOCK_OL: if(--r->depth==0) gap(ui,7); break;
        case MD_BLOCK_QUOTE: reading_flush(r); if(--r->quotes==0) gap(ui,5); break;
        case MD_BLOCK_H: reading_flush(r); r->level=0; break;
        case MD_BLOCK_CODE: reading_flush(r); r->kind=0; break;
        case MD_BLOCK_TH: case MD_BLOCK_TD:
            child(ui); quote(ui,r->text.s); r->text=buf(linebuf,sizeof linebuf); r->cell=0; break;
        case MD_BLOCK_TR: if(r->table==2) putc_(ui,']'); break;
        case MD_BLOCK_TABLE: add(ui,"]}"); gap(ui,8); r->table=0; r->blocks++; break;
        default: break;
    }
    return ui->fail || r->text.fail;
}

static int reading_text(MD_TEXTTYPE type, const MD_CHAR *s, MD_SIZE n, void *user) {
    Reading *r=user;
    if(r->ref_index>=0&&!r->image_depth){
        if(type==MD_TEXT_SOFTBR||type==MD_TEXT_BR)putc_(&r->ref_label,' ');
        else if(n<r->ref_label.cap-r->ref_label.n)addn(&r->ref_label,s,n);
    }
    if(r->kind!=MD_BLOCK_CODE) reading_prefix(r);
    if(type==MD_TEXT_NULLCHAR) utf(&r->text,0xfffd);
    else if(type==MD_TEXT_SOFTBR || (r->cell&&type==MD_TEXT_BR)) putc_(&r->text,' ');
    else if(type==MD_TEXT_BR) {
        putc_(&r->text,'\n');
        for(unsigned i=0;i<r->quotes && i<6;i++) add(&r->text,"› ");
    } else if(type==MD_TEXT_ENTITY) {
        if(n>3&&s[1]=='#') {
            unsigned base=10,i=2,c=0;
            if(s[i]=='x'||s[i]=='X') { base=16; i++; }
            for(;i+1<n&&c<=0x10ffff;i++) c=c*base+hex(s[i]);
            utf(&r->text,!c||c>0x10ffff||(c>=0xd800&&c<=0xdfff)?0xfffd:c);
        } else {
            const ENTITY *entity=entity_lookup(s,n);
            if(entity) {
                utf(&r->text,entity->codepoints[0]);
                if(entity->codepoints[1]) utf(&r->text,entity->codepoints[1]);
            } else addn(&r->text,s,n);
        }
    } else if(type==MD_TEXT_NORMAL) {
        size_t from=0;
        for(size_t i=0;i+2<n;i++) if(s[i]=='='&&s[i+1]=='=') {
            size_t j=i+3;
            while(j+1<n&&(s[j]!='='||s[j+1]!='=')) j++;
            if(j+1>=n) break;
            addn(&r->text,s+from,i-from); addn(&r->text,s+i+2,j-i-2);
            from=j+2; i=j+1;
        }
        addn(&r->text,s+from,n-from);
    } else addn(&r->text,s,n);
    return r->text.fail;
}

static int ignore_span(MD_SPANTYPE type, void *details, void *user) {
    (void)type; (void)details; (void)user; return 0;
}

static int reading_span_enter(MD_SPANTYPE type,void*details,void*user){
    Reading*r=user;
    if(type==MD_SPAN_IMG){r->image_depth++;return 0;}
    if((type!=MD_SPAN_WIKILINK&&type!=MD_SPAN_A)||r->ref_index>=0||r->image_depth)return 0;
    const MD_ATTRIBUTE*a=type==MD_SPAN_WIKILINK
       ?&((MD_SPAN_WIKILINK_DETAIL*)details)->target
       :&((MD_SPAN_A_DETAIL*)details)->href;
    MarkdownModel*m=r->model;
    if(!a->size)return 0;
    if(m->refs_count>=NOTE_REFS||a->size>=sizeof m->refs[0].target){m->refs_limited=1;return 0;}
    r->ref_index=(int)m->refs_count++;NoteRef*ref=&m->refs[r->ref_index];
    memcpy(ref->target,a->text,a->size);ref->target[a->size]=0;
    ref->wiki=type==MD_SPAN_WIKILINK;
    r->ref_label=buf(ref->label,sizeof ref->label);
    return 0;
}
static int reading_span_leave(MD_SPANTYPE type,void*details,void*user){
    (void)details;
    Reading*r=user;
    if(type==MD_SPAN_IMG){r->image_depth--;return 0;}
    if(!r->image_depth&&(type==MD_SPAN_WIKILINK||type==MD_SPAN_A))r->ref_index=-1;
    return 0;
}
static MarkdownModel* model_for(MarkdownModel*m,const char*s){
    size_t size=len(s);uint64_t d=hash(s);
    if(m->valid&&m->digest==d&&m->size==size)return m;
    m->valid=1;m->digest=d;m->size=size;
    m->headings_count=m->refs_count=0;m->headings_limited=m->refs_limited=0;
    B tree=buf(m->widget,sizeof m->widget);startpanel(&tree);
    const char*body=properties_parse(s,m->properties,&m->properties_count);
    Reading r={.ui=&tree,.text=buf(linebuf,sizeof linebuf),.model=m,
        .source=s,.source_len=size,.base_byte=(size_t)(body-s),.ref_index=-1};
    MD_PARSER parser={.flags=MARKDOWN_FLAGS,.enter_block=reading_enter,.leave_block=reading_leave,
        .enter_span=reading_span_enter,.leave_span=reading_span_leave,.text=reading_text};
    int result=md_parse(body,(MD_SIZE)(size-(size_t)(body-s)),&parser,&r);
    endcol(&tree);m->failed=result!=0||tree.fail;
    if(m->failed)m->headings_count=m->refs_count=0;
    return m;
}
static void render_reading(B *ui,const char*s){
    MarkdownModel*m=model_for(&reading_model,s);
    if(m->failed)muted(ui,"Не удалось отобразить заметку. Исходник доступен в режиме MD.");
    else {child(ui);add(ui,m->widget);}
}
