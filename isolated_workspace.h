/* One synchronous worker per plugin. No background I/O in this stage. */
typedef struct {
    int active;
    char root[4096], requested[4096], note[4096], problem[256];
    char source[N], candidate[N];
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

static void draw_workspace(void) {
    B ui = buf(panel,sizeof panel);
    startpanel(&ui);
    textnode(&ui,"heading","Trobsidian");
    muted(&ui,"Тестовый режим API 8: чтение Markdown в одной вкладке.");
    if (!*workspace.root) {
        muted(&ui,"Откройте проект в TrorPad, затем разрешите читать Markdown из его папки.");
        button(&ui,"use_project","Использовать папку проекта",1);
    } else {
        muted(&ui,workspace.root);
        startcol(&ui,"row");
        button(&ui,"use_project","Выбрать текущий проект",0);
        endcol(&ui);
        child(&ui);
        add(&ui,"{\"type\":\"input\",\"id\":\"note_path\",\"hint\":\"Заметка.md или Папка/Заметка.md\",\"value\":");
        quote(&ui,workspace.requested);
        putc_(&ui,'}');
        button(&ui,"open_note","Открыть Markdown",1);
    }
    if (*workspace.problem) textnode(&ui,"text",workspace.problem);
    if (*workspace.note) {
        rule(&ui);
        muted(&ui,workspace.note);
        gap(&ui,8);
        if (!*workspace.source) muted(&ui,"Пустая заметка.");
        else render_reading(&ui,workspace.source);
    }
    publish(&ui,"notes");
}

static void workspace_error(const char *message) {
    cp(workspace.problem,sizeof workspace.problem,message);
    draw_workspace();
}

static void bind_project(void) {
    char project[4096];
    if (!current_project(project)) {
        workspace_error("Нет открытой папки проекта. Сначала выберите её в TrorPad.");
        return;
    }
    if (!eq(workspace.root,project)) {
        cp(workspace.root,sizeof workspace.root,project);
        workspace.requested[0] = workspace.note[0] = workspace.source[0] = 0;
    }
    workspace.problem[0] = 0;
    draw_workspace();
}

static void open_note(void) {
    char project[4096];
    if (!*workspace.root) {
        workspace_error("Сначала разрешите чтение из папки проекта.");
        return;
    }
    if (!valid_note(workspace.requested)) {
        workspace_error("Укажите безопасный путь к .md или .markdown внутри выбранной папки.");
        return;
    }
    if (!current_project(project) || !eq(workspace.root,project)) {
        workspace_error("Проект TrorPad изменился. Вернитесь к исходному проекту или выберите текущий.");
        return;
    }
    const char *payload = call1("read_file","path",workspace.requested);
    if (!decode(payload,workspace.candidate,sizeof workspace.candidate)) {
        workspace_error("Заметка недоступна, не в UTF-8 или превышает лимит (512 КБ).");
        return;
    }
    cp(workspace.note,sizeof workspace.note,workspace.requested);
    cp(workspace.source,sizeof workspace.source,workspace.candidate);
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
    if (eq(event,"panel_open")) { workspace.active = 1; draw_workspace(); return 0; }
    if (!workspace.active || !eq(event,"panel") || !decode(field(params,"id"),id,sizeof id)) return 0;
    if (eq(id,"note_path")) {
        if (!*workspace.root) return 0;
        if (!decode(field(params,"value"),workspace.requested,sizeof workspace.requested))
            workspace.requested[0] = 0;
    } else if (eq(id,"use_project")) bind_project();
    else if (eq(id,"open_note")) open_note();
    return 0;
}
