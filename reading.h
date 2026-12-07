/* Native, read-only projection of MD4C events onto TrorPad API 8 widgets. */
typedef struct {
    B *ui;
    B text;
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

static void reading_flush(Reading *r) {
    if(!r->text.n) return;
    if(r->cell) {
        child(r->ui); quote(r->ui,r->text.s);
    } else {
        if(r->level) {
            if(r->blocks) gap(r->ui,r->level<=2?14:7);
            if(r->level<=2) textnode(r->ui,"heading",r->text.s);
            else styled_text(r->ui,r->text.s,1,r->level>=5);
            gap(r->ui,4);
        } else if(r->kind==MD_BLOCK_CODE) {
            if(r->text.s[r->text.n-1]=='\n') r->text.s[--r->text.n]=0;
            textnode(r->ui,"code",r->text.s);
            gap(r->ui,6);
        } else {
            textnode(r->ui,"text",r->text.s);
            if(!r->depth) gap(r->ui,r->quotes?3:7);
        }
        r->blocks++;
    }
    r->text=buf(linebuf,sizeof linebuf);
}

static void reading_prefix(Reading *r) {
    if(r->text.n || r->cell) return;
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
        case MD_BLOCK_H: reading_flush(r); r->level=((MD_BLOCK_H_DETAIL*)details)->level; break;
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

static void render_reading(B *ui, const char *s) {
    size_t start=ui->n;
    Reading r={.ui=ui,.text=buf(linebuf,sizeof linebuf)};
    MD_PARSER parser={.flags=MARKDOWN_FLAGS,.enter_block=reading_enter,.leave_block=reading_leave,
        .enter_span=ignore_span,.leave_span=ignore_span,.text=reading_text};
    if(md_parse(s,(MD_SIZE)len(s),&parser,&r)!=0) {
        ui->n=start; ui->s[start]=0; ui->fail=0;
        muted(ui,"Не удалось отобразить заметку. Исходник доступен в режиме MD.");
    }
}
