/* One synchronous worker per plugin. No background I/O in this stage. */
#define WORKSPACE_HISTORY_LIMIT 32
#ifdef TROBSIDIAN_STOCK
static const int stock_only = 1;
#else
static const int stock_only = 0;
#endif
enum { RecentLimit = 6 };
typedef struct { char path[4096]; unsigned serial; } RecentNote;
typedef struct {
    int active, partial, workspace_split, native_history, vault_mode;
    char grant[64];
    int recents_open;
    unsigned recent_count, next_serial;
    RecentNote recent[RecentLimit];
    unsigned history_len, history_pos, reader_epoch, outline_visit;
    char history[WORKSPACE_HISTORY_LIMIT][4096];
    char tree[N];
    char root[4096], requested[4096], note[4096], problem[256];
    // The host accepts N bytes of UTF-8 note content; reserve its C terminator.
    char source[N+1], candidate[N+1];
} Workspace;

static Workspace workspace;

static int ascii_fold(int c) { return c >= 'A' && c <= 'Z' ? c + ('a' - 'A') : c; }
static int ascii_matches(const char *s, size_t n, const char *key) {
    if (n != len(key)) return 0;
    for (size_t i = 0; i < n; ++i) if (ascii_fold((unsigned char)s[i]) != key[i]) return 0;
    return 1;
}

static int valid_component(const char *s, size_t n) {
    if (!n || s[0] == ' ' || s[n-1] == '.' || s[n-1] == ' ') return 0;
    if (ascii_matches(s,n,".obsidian") || ascii_matches(s,n,".git") || ascii_matches(s,n,".trash")) return 0;
    size_t stem = 0;
    while (stem < n && s[stem] != '.') stem++;
    while (stem && s[stem-1] == ' ') stem--;
    if (ascii_matches(s,stem,"con") || ascii_matches(s,stem,"prn") ||
        ascii_matches(s,stem,"aux") || ascii_matches(s,stem,"nul") ||
        ascii_matches(s,stem,"conin$") || ascii_matches(s,stem,"conout$")) return 0;
    if ((stem == 4 || stem == 5) && (ascii_matches(s,3,"com") || ascii_matches(s,3,"lpt"))) {
        const unsigned char *d = (const unsigned char *)s + 3;
        if ((stem == 4 && *d >= '0' && *d <= '9') ||
            (stem == 5 && d[0] == 0xc2 && (d[1] == 0xb9 || d[1] == 0xb2 || d[1] == 0xb3))) return 0;
    }
    return 1;
}

/* Confine lexical input regardless of OS; the host checks actual filesystem
 * containment (including symlinks). Use '/' in relative note paths everywhere. */
static int valid_note(const char *value) {
    if (!markdown_path(value)) return 0;
    const char *component = value;
    for (const char *p = value; ; ++p) {
        const unsigned char c = (unsigned char)*p;
        if (!c || c == '/') {
            if (!valid_component(component, (size_t)(p - component))) return 0;
            if (!c) return 1;
            component = p + 1;
        } else if (c < 32 || c == 127 || c == '\\' || c == ':' || c == '*' ||
            c == '?' || c == '|' || c == '"' || c == '<' || c == '>') return 0;
    }
}

/* API 8 exposes project root via info. Never consume path, text or syntax. */
static int current_project(char *out) {
    const char *response = call0("info");
    return decode(field(response,"root"),out,4096) && *out;
}

static int has_history_buttons(void) {
    return workspace.history_pos || workspace.history_pos+1<workspace.history_len;
}

static void history_buttons(B *ui) {
    if (workspace.history_pos) button(ui,"note_back","Назад",0);
    if (workspace.history_pos+1<workspace.history_len) button(ui,"note_forward","Вперёд",0);
}

static void recent_id(char out[32], unsigned serial) {
    B id = buf(out,32);
    add(&id,"recent_");
    number(&id,serial);
}

static void remember_read(const char *path) {
    unsigned index = 0;
    while (index < workspace.recent_count && !eq(workspace.recent[index].path,path)) ++index;
    RecentNote entry;
    if (index < workspace.recent_count) {
        entry = workspace.recent[index];
    } else {
        /* Do not recycle old button ids after a project switch or eviction. */
        if (workspace.next_serial == UINT32_MAX) return;
        entry.serial = ++workspace.next_serial;
        cp(entry.path,sizeof entry.path,path);
        if (workspace.recent_count < RecentLimit) ++workspace.recent_count;
        else index = RecentLimit - 1;
    }
    while (index) {
        workspace.recent[index] = workspace.recent[index-1];
        --index;
    }
    workspace.recent[0] = entry;
}

static void draw_workspace(void) {
    B ui = buf(panel,sizeof panel);
    const int split = workspace.workspace_split && *workspace.tree && *workspace.root;
    add(&ui,"{\"type\":");
    quote(&ui,split?"workspace_split":"column");
    if (workspace.vault_mode) {
        add(&ui,",\"workspace_generation\":");
        quote(&ui,workspace.grant);
    }
    if (split) {
        char scope[32];
        B identity = buf(scope,sizeof scope);
        add(&identity,"project-");
        number(&identity,workspace.reader_epoch);
        add(&ui,",\"workspace_reader\":{\"scope\":");
        quote(&ui,workspace.vault_mode?workspace.grant:scope);
        add(&ui,",\"page\":");
        quote(&ui,workspace.note);
        putc_(&ui,'}');
        if (*workspace.note) {
            add(&ui,",\"workspace_outline_visit\":");
            number(&ui,workspace.outline_visit);
        }
        if (workspace.native_history && has_history_buttons()) {
            add(&ui,",\"workspace_navigation\":{\"type\":\"row\",\"children\":[");
            history_buttons(&ui);
            endcol(&ui);
        }
    }
    add(&ui,",\"children\":[");
    if (split) startcol(&ui,"column");
    textnode(&ui,"heading","Trobsidian");
    muted(&ui,"Только чтение · файлы не изменяются.");
    if (!*workspace.root) {
        if (workspace.vault_mode) muted(&ui,"Выберите хранилище в системном диалоге.");
        else {
            muted(&ui,"Для начала откройте папку в TrorPad.");
            button(&ui,"use_project","Использовать папку проекта",1);
        }
    } else {
        char folder[4140];
        B label = buf(folder, sizeof folder);
        add(&label, "Папка заметок: ");
        add(&label, workspace.root);
        muted(&ui,folder);
        if (!workspace.vault_mode) {
            startcol(&ui,"row");
            button(&ui,"use_project","Сменить на папку проекта",0);
            if (stock_only && workspace.recent_count)
                button(&ui,"toggle_recents",workspace.recents_open ? "Скрыть недавние" : "Недавние заметки",0);
            endcol(&ui);
        }
        if (*workspace.tree) {
            button(&ui,"refresh_tree","Обновить дерево",0);
            if (workspace.partial) muted(&ui,"Дерево показано частично.");
            if (eq(workspace.tree,"[]")) muted(&ui,"В этой папке пока нет заметок.");
            else {
                child(&ui);
                add(&ui,"{\"type\":\"tree\",\"id\":\"note_tree\"");
                if (split) add(&ui,",\"inline\":true");
                else add(&ui,",\"height\":260");
                add(&ui,",\"items\":");
                add(&ui,workspace.tree);
                if (*workspace.note) {
                    char id[4100];
                    B key = buf(id,sizeof id);
                    add(&key,"n:");
                    add(&key,workspace.note);
                    add(&ui,",\"selected\":");
                    quote(&ui,id);
                }
                putc_(&ui,'}');
            }
        } else if (workspace.vault_mode) {
            button(&ui,"refresh_tree","Обновить дерево",0);
        } else {
            child(&ui);
            add(&ui,"{\"type\":\"input\",\"id\":\"note_path\",\"hint\":\"Путь внутри папки: Папка/Заметка.md\",\"value\":");
            quote(&ui,workspace.requested);
            putc_(&ui,'}');
            button(&ui,"open_note","Открыть заметку",1);
            if (stock_only && workspace.recents_open) {
                muted(&ui,"Ранее открытые в этой сессии.");
                for (unsigned i = 0; i < workspace.recent_count; ++i) {
                    char id[32];
                    recent_id(id,workspace.recent[i].serial);
                    button(&ui,id,workspace.recent[i].path,0);
                }
            }
        }
    }
    if (split) {
        endcol(&ui);
        startcol(&ui,"column");
        if (!*workspace.note && !*workspace.problem)
            muted(&ui,"Выберите заметку в дереве файлов.");
    }
    if (*workspace.problem) textnode(&ui,"text",workspace.problem);
    if (*workspace.note) {
        if (!split) rule(&ui);
        if ((!split || !workspace.native_history) && has_history_buttons()) {
            startcol(&ui,"row");
            history_buttons(&ui);
            endcol(&ui);
        }
        muted(&ui,workspace.note);
        gap(&ui,8);
        const char *content = workspace.source;
        // Treat UTF-8 BOM as metadata, not part of the first Markdown token.
        if (starts(content,"\xef\xbb\xbf")) content += 3;
        if (!*content) muted(&ui,"Пустая заметка.");
        else render_reading(&ui,content);
    }
    if (split) endcol(&ui);
    publish(&ui,"notes");
}

static void workspace_error(const char *message) {
    cp(workspace.problem,sizeof workspace.problem,message);
    draw_workspace();
}

/* A stock API 8 host doesn't provide a directory listing. Keep a safe
 * legacy fallback instead of asking for a shell or Git permission. */
static int refresh_tree(void) {
    if (stock_only) return 0;
    const char *response = workspace.vault_mode
        ? call1("list_vault_notes","grant",workspace.grant) : call0("list_notes");
    const char *items = field(response,"items");
    if (!items || *items != '[') return 0;
    const char *end = endval(items);
    size_t bytes = (size_t)(end-items);
    if (!bytes || bytes >= sizeof workspace.tree || end[-1] != ']') return 0;
    cut(workspace.tree,sizeof workspace.tree,items,end);
    const char *partial = field(response,"partial");
    workspace.partial = partial && starts(partial,"true");
    const char *split = field(response,"workspace_split");
    workspace.workspace_split = split && starts(split,"true");
    const char *history = field(response,"workspace_native_history");
    workspace.native_history = history && starts(history,"true");
    return 1;
}

static void clear_view(void) {
    workspace.reader_epoch++;
    workspace.history_len = workspace.history_pos = 0;
    workspace.recent_count = 0;
    workspace.recents_open = 0;
    workspace.requested[0] = workspace.note[0] = workspace.source[0] = workspace.tree[0] = 0;
    workspace.problem[0] = 0;
    workspace.partial = workspace.workspace_split = workspace.native_history = 0;
}

/* Once the modern host API is seen, never fall back to project I/O. */
static void sync_vault(void) {
    if (stock_only) return;
    char grant[sizeof workspace.grant] = {0}, label[sizeof workspace.root] = {0};
    const char *status = call0("vault_status");
    const char *available = field(status,"available");
    const int capable = available && starts(available,"true");
    if (!capable && !workspace.vault_mode) return;
    if (capable && (!decode(field(status,"grant"),grant,sizeof grant)
        || !decode(field(status,"label"),label,sizeof label) || !*label)) grant[0] = 0;
    if (workspace.vault_mode && eq(workspace.grant,grant)) return;
    workspace.vault_mode = 1;
    clear_view();
    cp(workspace.grant,sizeof workspace.grant,grant);
    cp(workspace.root,sizeof workspace.root,*grant?label:"");
    if (*grant && !refresh_tree()) cp(workspace.problem,sizeof workspace.problem,"Не удалось обновить дерево заметок.");
}

static int current_grant(const char *params) {
    char grant[sizeof workspace.grant];
    return *workspace.grant && decode(field(params,"grant"),grant,sizeof grant) && eq(workspace.grant,grant);
}

static const char *read_in_vault(void) {
    B req_buf = req("read_vault_note");
    add(&req_buf,"\"grant\":");
    quote(&req_buf,workspace.grant);
    add(&req_buf,",\"path\":");
    quote(&req_buf,workspace.requested);
    return send(&req_buf);
}

static void bind_project(void) {
    if (workspace.vault_mode) return;
    char project[4096];
    if (!current_project(project)) {
        workspace_error("Сначала откройте папку в TrorPad, затем нажмите кнопку ещё раз.");
        return;
    }
    if (!eq(workspace.root,project)) {
        cp(workspace.root,sizeof workspace.root,project);
        clear_view();
    }
    refresh_tree();
    workspace.problem[0] = 0;
    draw_workspace();
}

static void remember_visit(void) {
    if (workspace.history_len && eq(workspace.history[workspace.history_pos],workspace.note)) return;
    unsigned next = workspace.history_len ? workspace.history_pos+1 : 0;
    if (next == WORKSPACE_HISTORY_LIMIT) {
        for (unsigned i=1;i<WORKSPACE_HISTORY_LIMIT;i++)
            cp(workspace.history[i-1],sizeof workspace.history[i-1],workspace.history[i]);
        next--;
    }
    cp(workspace.history[next],sizeof workspace.history[next],workspace.note);
    workspace.history_len = next+1;
    workspace.history_pos = next;
}

static void open_note(int history_target) {
    char project[4096];
    if (!*workspace.root) {
        workspace_error("Сначала разрешите чтение из папки проекта.");
        return;
    }
    if (!*workspace.requested) {
        workspace_error("Введите имя файла или путь внутри папки заметок, например Папка/Заметка.md.");
        return;
    }
    for (char *p = workspace.requested; *p; ++p) if (*p == '\\') *p = '/';
    if (!valid_note(workspace.requested)) {
        workspace_error("Нужен путь внутри папки заметок с расширением .md или .markdown.");
        return;
    }
    if (!workspace.vault_mode && (!current_project(project) || !eq(workspace.root,project))) {
        workspace_error("Проект TrorPad изменился. Вернитесь к исходному проекту или выберите текущий.");
        return;
    }
    const char *payload = !stock_only && workspace.vault_mode
        ? read_in_vault() : call1("read_file","path",workspace.requested);
    if (!decode(payload,workspace.candidate,sizeof workspace.candidate)) {
        const char *reason = " Проверьте путь, UTF-8 и размер (до 512 КБ).";
        const char *prefix = "Не удалось открыть «", *suffix = "».";
        B error = buf(workspace.problem, sizeof workspace.problem);
        if (len(prefix) + len(workspace.requested) + len(suffix) + len(reason) < sizeof workspace.problem) {
            add(&error,prefix);
            add(&error,workspace.requested);
            add(&error,suffix);
        } else {
            add(&error,"Не удалось открыть заметку.");
        }
        add(&error,reason);
        draw_workspace();
        return;
    }
    if (!++workspace.outline_visit) ++workspace.outline_visit;
    cp(workspace.note,sizeof workspace.note,workspace.requested);
    cp(workspace.source,sizeof workspace.source,workspace.candidate);
    if (stock_only) remember_read(workspace.note);
    if (history_target>=0) workspace.history_pos=(unsigned)history_target;
    else remember_visit();
    workspace.problem[0] = 0;
    draw_workspace();
}

__attribute__((export_name("trorpad_alloc"))) unsigned alloc(unsigned n) {
    return n >= J ? 0 : (unsigned)(uintptr_t)incoming;
}
__attribute__((export_name("trorpad_free"))) void free_(unsigned p,unsigned n) { (void)p;(void)n; }
__attribute__((export_name("trorpad_handle"))) uint64_t handle(unsigned p,unsigned n) {
    if (n >= J || p != (unsigned)(uintptr_t)incoming) return 0;
    char *message = (char *)(uintptr_t)p;
    message[n] = 0;
    char method[24], event[24], pane[24], id[32];
    if (!decode(field(message,"method"),method,sizeof method)) return 0;
    if (eq(method,"initialize")) { memset(&workspace,0,sizeof workspace); return 0; }
    if (!eq(method,"event")) return 0;
    const char *params = field(message,"params");
    if (!decode(field(params,"name"),event,sizeof event) ||
        !decode(field(params,"panel"),pane,sizeof pane) || !eq(pane,"notes")) return 0;
    if (eq(event,"panel_open")) {
        workspace.active = 1;
        if (!++workspace.outline_visit) ++workspace.outline_visit;
        sync_vault();
        draw_workspace();
        return 0;
    }
    if (workspace.active && eq(event,"vault_changed")) { sync_vault(); draw_workspace(); return 0; }
    if (!workspace.active || !eq(event,"panel") || !decode(field(params,"id"),id,sizeof id)) return 0;
    if (eq(id,"note_path")) {
        if (workspace.vault_mode || !*workspace.root) return 0;
        if (!decode(field(params,"value"),workspace.requested,sizeof workspace.requested))
            workspace.requested[0] = 0;
    } else if (eq(id,"use_project")) bind_project();
    else if (eq(id,"refresh_tree")) {
        char project[4096];
        if (workspace.vault_mode) {
            if (!current_grant(params)) return 0;
            if (!refresh_tree()) workspace_error("Не удалось обновить дерево заметок.");
            else { workspace.problem[0] = 0; draw_workspace(); }
        } else if (!*workspace.root || !current_project(project) || !eq(workspace.root,project))
            workspace_error("Проект TrorPad изменился. Вернитесь к исходному проекту или выберите текущий.");
        else { refresh_tree(); draw_workspace(); }
    } else if (eq(id,"note_back") || eq(id,"note_forward")) {
        if (workspace.vault_mode && !current_grant(params)) return 0;
        int target=(int)workspace.history_pos+(eq(id,"note_back")?-1:1);
        if (target<0 || (unsigned)target>=workspace.history_len) return 0;
        cp(workspace.requested,sizeof workspace.requested,workspace.history[target]);
        open_note(target);
    } else if (eq(id,"note_tree")) {
        if (workspace.vault_mode && !current_grant(params)) return 0;
        char selected[4100];
        if (*workspace.tree && decode(field(field(params,"value"),"id"),selected,sizeof selected)
            && starts(selected,"n:") && valid_note(selected+2) && len(selected+2)<sizeof workspace.requested) {
            cp(workspace.requested,sizeof workspace.requested,selected+2);
            open_note(-1);
        }
    } else if (eq(id,"open_note") && !workspace.vault_mode) open_note(-1);
    else if (stock_only && eq(id,"toggle_recents") && workspace.recent_count) {
        workspace.recents_open = !workspace.recents_open;
        draw_workspace();
    } else if (stock_only && workspace.recents_open && starts(id,"recent_")) {
        for (unsigned i = 0; i < workspace.recent_count; ++i) {
            char expected[32];
            recent_id(expected,workspace.recent[i].serial);
            if (!eq(id,expected)) continue;
            cp(workspace.requested,sizeof workspace.requested,workspace.recent[i].path);
            open_note(-1);
            break;
        }
    }
    return 0;
}
