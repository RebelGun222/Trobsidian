/* Intent state belongs to the plugin, not the host document version. */
typedef struct {
    char target[4096], root[4096], origin[4096], superseded[4096], fragment[1024];
} Navigation;
typedef struct {
    char id[128], kind[32], root[4096], path[4096];
    uint64_t digest;
    unsigned nonce, revision;
    int bound;
} Dialog;
static Navigation nav;
static Dialog dialog;
static void cancel_navigation(void){nav.target[0]=nav.superseded[0]=nav.fragment[0]=0;}
static void cancel_dialog(void){dialog.id[0]=0;}
static B begin_dialog(const char*method,const char*kind,int bound){
    load_doc();
    B b=req(method);
    B id=buf(dialog.id,sizeof dialog.id);
    add(&id,kind);putc_(&id,':');number(&id,++dialog.nonce);
    cp(dialog.kind,sizeof dialog.kind,kind);
    cp(dialog.root,sizeof dialog.root,root);
    cp(dialog.path,sizeof dialog.path,path);
    dialog.digest=hash(doc);dialog.revision=revision;dialog.bound=bound==2?*path!=0:bound;
    add(&b,"\"id\":");quote(&b,dialog.id);return b;
}
static int take_dialog(const char*id,char*kind){
    if(!*dialog.id||!eq(id,dialog.id))return 0;
    cancel_dialog();
    load_doc();
    if(!eq(root,dialog.root))return 0;
    if(dialog.bound&&(!*dialog.path||!eq(path,dialog.path)||hash(doc)!=dialog.digest||revision!=dialog.revision))return 0;
    cp(kind,32,dialog.kind);
    return 1;
}
