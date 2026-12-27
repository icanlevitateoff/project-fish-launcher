/*
 * fish-broker.exe
 *
 * Runs inside the Proton (Wine) prefix and does, on behalf of the native Linux
 * launcher, everything that needs the Windows API of the prefix:
 *  - starting Windows processes (optionally suspended) and relaying their
 *    stdout/stderr line by line,
 *  - injecting DLLs with LoadLibraryW + CreateRemoteThread,
 *  - suspending, resuming and killing processes.
 *
 * All the processes are started from this single broker, so they live in one
 * Steam Linux Runtime container and share one wineserver.
 *
 * The launcher listens on 127.0.0.1:PORT and starts the broker with
 * "-p PORT -t TOKEN". The broker connects and sends "hello TOKEN VERSION".
 * A loopback socket is used instead of stdio because Wine sockets are plain
 * host sockets, while stdio has to cross umu, pressure-vessel, Proton and the
 * Wine console layer, which all may print their own text.
 *
 * Protocol: one command per line from the launcher, one event per line back.
 * Fields are separated by TAB. Inside a field, '\\' '\t' '\n' are escaped as
 * "\\\\", "\\t", "\\n" and '\r' is dropped. Text is UTF-8.
 *
 * Commands                                      Events
 *   ping                                          pong
 *   setenv  NAME VALUE                            ok      setenv NAME
 *   launch  ID FLAGS EXE CWD CMDLINE [ALLOW]      started ID WINPID ALLOWED | error ID MESSAGE
 *   inject  ID DLL                                injected ID MODULE | error ID MESSAGE
 *   suspend ID / resume ID / kill ID              ok ID VERB         | error ID MESSAGE
 *   quit                                          (kills every child, then exits)
 * Asynchronous events:
 *   hello TOKEN VERSION (first line), out ID LINE, err ID LINE, exit ID CODE
 * With -n there is no display, and the programs get a desktop that needs none.
 * With -v the broker traces what it does on stderr.
 *
 * FLAGS is a string of characters: 's' = keep the process suspended.
 *
 * ALLOW is a list such as "-nosound -nullrhi". The game ignores every argument
 * that isn't on a list inside its program, so these are put on that list, in
 * the memory of the new process only. ALLOWED says how that went: "" when it
 * wasn't asked for, "yes", or the reason why not.
 *
 * Every child is assigned to a job object with KILL_ON_JOB_CLOSE, so if the
 * launcher dies (the socket closes) or the broker is killed, the game goes too.
 */

#define WIN32_LEAN_AND_MEAN
#include <winsock2.h>
#ifndef UNICODE
#define UNICODE
#endif
#define _UNICODE
#include <windows.h>
#include <stdarg.h>
#include <stddef.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define BROKER_VERSION "1"
#define MAX_CHILDREN 64
#define MAX_LINE (1 << 20)

typedef LONG (NTAPI *NtProcessFn)(HANDLE);
typedef LONG (NTAPI *NtQueryFn)(HANDLE, ULONG, PVOID, ULONG, PULONG);

typedef struct {
    int used;
    char id[64];
    HANDLE process;
    HANDLE thread;
    DWORD pid;
    int suspended_at_start;
    HANDLE out_reader;
    HANDLE err_reader;
} Child;

typedef struct {
    Child *child;
    HANDLE pipe;
    const char *kind;
} ReaderArgs;

static CRITICAL_SECTION g_out_lock;
static CRITICAL_SECTION g_children_lock;
static Child g_children[MAX_CHILDREN];
static HANDLE g_job;
static SOCKET g_socket = INVALID_SOCKET;
static int g_verbose;
static wchar_t *g_desktop;
static NtProcessFn g_nt_suspend;
static NtProcessFn g_nt_resume;
static NtQueryFn g_nt_query;

/* ---------- output ---------- */

static void write_raw(const char *data, size_t len) {
    while (len > 0) {
        int sent = send(g_socket, data, (int) len, 0);
        if (sent <= 0) {
            return;
        }
        data += sent;
        len -= (size_t) sent;
    }
}

/* Appends src escaped into dst, returns new length. dst must hold 2*len+1. */
static size_t escape_into(char *dst, const char *src, size_t len) {
    size_t o = 0;
    for (size_t i = 0; i < len; i++) {
        char c = src[i];
        if (c == '\\') { dst[o++] = '\\'; dst[o++] = '\\'; }
        else if (c == '\t') { dst[o++] = '\\'; dst[o++] = 't'; }
        else if (c == '\n') { dst[o++] = '\\'; dst[o++] = 'n'; }
        else if (c == '\r') { }
        else dst[o++] = c;
    }
    return o;
}

/* Emits an event made of n fields; field lengths are strlen unless lens given. */
static void emit_fields(int n, const char **fields, const size_t *lens) {
    size_t total = 2;
    for (int i = 0; i < n; i++) {
        total += (lens ? lens[i] : strlen(fields[i])) * 2 + 1;
    }
    char *buffer = (char *) malloc(total);
    if (!buffer) return;
    size_t o = 0;
    for (int i = 0; i < n; i++) {
        if (i > 0) buffer[o++] = '\t';
        o += escape_into(buffer + o, fields[i], lens ? lens[i] : strlen(fields[i]));
    }
    buffer[o++] = '\n';
    EnterCriticalSection(&g_out_lock);
    write_raw(buffer, o);
    LeaveCriticalSection(&g_out_lock);
    free(buffer);
}

static void emit2(const char *a, const char *b) { const char *f[] = {a, b}; emit_fields(2, f, NULL); }
static void emit3(const char *a, const char *b, const char *c) { const char *f[] = {a, b, c}; emit_fields(3, f, NULL); }

static void emit_error(const char *id, const char *what) {
    char message[512];
    DWORD code = GetLastError();
    snprintf(message, sizeof(message), "%s (win32 error %lu)", what, (unsigned long) code);
    emit3("error", id, message);
}

static void vlog(const char *format, ...) {
    if (!g_verbose) return;
    char message[1024];
    va_list args;
    va_start(args, format);
    vsnprintf(message, sizeof(message), format, args);
    va_end(args);
    fprintf(stderr, "[fish-broker] %s\n", message);
    fflush(stderr);
}

/* ---------- strings ---------- */

static wchar_t *utf8_to_wide(const char *text) {
    int size = MultiByteToWideChar(CP_UTF8, 0, text, -1, NULL, 0);
    if (size <= 0) return NULL;
    wchar_t *result = (wchar_t *) malloc(sizeof(wchar_t) * size);
    if (!result) return NULL;
    MultiByteToWideChar(CP_UTF8, 0, text, -1, result, size);
    return result;
}

/* Unescapes in place. */
static void unescape(char *s) {
    char *r = s, *w = s;
    while (*r) {
        if (*r == '\\' && r[1]) {
            r++;
            if (*r == 't') *w++ = '\t';
            else if (*r == 'n') *w++ = '\n';
            else *w++ = *r;
            r++;
        } else {
            *w++ = *r++;
        }
    }
    *w = 0;
}

/* Splits a line in place on TABs. Returns the number of fields. */
static int split_fields(char *line, char **fields, int max) {
    int n = 0;
    char *start = line;
    for (char *p = line;; p++) {
        if (*p == '\t' || *p == 0) {
            int end = *p == 0;
            *p = 0;
            if (n < max) {
                unescape(start);
                fields[n++] = start;
            }
            if (end) break;
            start = p + 1;
        }
    }
    return n;
}

/* ---------- children ---------- */

static Child *find_child(const char *id) {
    for (int i = 0; i < MAX_CHILDREN; i++) {
        if (g_children[i].used && strcmp(g_children[i].id, id) == 0) {
            return &g_children[i];
        }
    }
    return NULL;
}

static Child *allocate_child(const char *id) {
    for (int i = 0; i < MAX_CHILDREN; i++) {
        if (!g_children[i].used) {
            memset(&g_children[i], 0, sizeof(Child));
            g_children[i].used = 1;
            strncpy(g_children[i].id, id, sizeof(g_children[i].id) - 1);
            return &g_children[i];
        }
    }
    return NULL;
}

static DWORD WINAPI reader_thread(LPVOID param) {
    ReaderArgs *args = (ReaderArgs *) param;
    char *line = (char *) malloc(MAX_LINE);
    size_t used = 0;
    char chunk[4096];
    DWORD read;
    while (line && ReadFile(args->pipe, chunk, sizeof(chunk), &read, NULL) && read > 0) {
        for (DWORD i = 0; i < read; i++) {
            char c = chunk[i];
            if (c == '\n' || used == MAX_LINE - 1) {
                const char *f[] = {args->kind, args->child->id, line};
                size_t l[] = {strlen(args->kind), strlen(args->child->id), used};
                emit_fields(3, f, l);
                used = 0;
                if (c == '\n') continue;
            }
            line[used++] = c;
        }
    }
    if (line && used > 0) {
        const char *f[] = {args->kind, args->child->id, line};
        size_t l[] = {strlen(args->kind), strlen(args->child->id), used};
        emit_fields(3, f, l);
    }
    free(line);
    CloseHandle(args->pipe);
    free(args);
    return 0;
}

static DWORD WINAPI exit_thread(LPVOID param) {
    Child *child = (Child *) param;
    WaitForSingleObject(child->process, INFINITE);
    DWORD code = 0;
    GetExitCodeProcess(child->process, &code);
    /* Let the readers flush what the process wrote before dying. Grandchildren
       may hold the pipes open, so don't wait forever. */
    HANDLE readers[2] = {child->out_reader, child->err_reader};
    WaitForMultipleObjects(2, readers, TRUE, 2000);
    char code_text[32];
    snprintf(code_text, sizeof(code_text), "%lu", (unsigned long) code);
    vlog("process %s (pid %lu) exited with %lu", child->id, (unsigned long) child->pid, (unsigned long) code);
    EnterCriticalSection(&g_children_lock);
    char id[64];
    strncpy(id, child->id, sizeof(id));
    CloseHandle(child->process);
    if (child->thread) CloseHandle(child->thread);
    CloseHandle(child->out_reader);
    CloseHandle(child->err_reader);
    child->used = 0;
    LeaveCriticalSection(&g_children_lock);
    emit3("exit", id, code_text);
    return 0;
}

static int create_pipe(HANDLE *read_end, HANDLE *write_end) {
    SECURITY_ATTRIBUTES sa = {sizeof(sa), NULL, TRUE};
    if (!CreatePipe(read_end, write_end, &sa, 0)) return 0;
    SetHandleInformation(*read_end, HANDLE_FLAG_INHERIT, 0);
    return 1;
}

/* ---------- the game's list of allowed arguments ---------- */

#define MAX_LIST 8192
#define SCAN_CHUNK (1 << 20)

/* The list starts with this in every version from 4.5 to 27.11. A second, shorter one is only for the log. */
static const wchar_t LIST_START[] = L"-skippatchcheck ";

static int read_memory(HANDLE process, const char *address, void *buffer, SIZE_T size) {
    SIZE_T read = 0;
    return ReadProcessMemory(process, address, buffer, size, &read) && read == size;
}

/* Where in the new process its program is, or NULL */
static char *image_base(HANDLE process) {
    struct { PVOID reserved; char *peb; PVOID reserved2[2]; ULONG_PTR pid; PVOID reserved3; } info;
    char *base = NULL;
    if (!g_nt_query || g_nt_query(process, 0, &info, sizeof(info), NULL) != 0) return NULL;
    return read_memory(process, info.peb + 0x10, &base, sizeof(base)) ? base : NULL;
}

/* Finds the list in one part of the program, or returns NULL */
static char *find_list(HANDLE process, char *start, size_t size, char *buffer) {
    const size_t needle = sizeof(LIST_START) - sizeof(wchar_t);
    for (size_t offset = 0; offset < size; offset += SCAN_CHUNK - needle) {
        size_t length = size - offset < SCAN_CHUNK ? size - offset : SCAN_CHUNK;
        if (!read_memory(process, start + offset, buffer, length)) return NULL;
        for (size_t i = 0; i + needle <= length; i += 2) {
            if (buffer[i] == '-' && memcmp(buffer + i, LIST_START, needle) == 0) return start + offset + i;
        }
        if (length < SCAN_CHUNK) break;
    }
    return NULL;
}

static int has_argument(const wchar_t *list, const wchar_t *argument) {
    size_t length = wcslen(argument);
    for (const wchar_t *p = list; (p = wcsstr(p, argument)); p += length) {
        if ((p == list || p[-1] == L' ') && (p[length] == L' ' || p[length] == 0)) return 1;
    }
    return 0;
}

static void remove_argument(wchar_t *list, const wchar_t *argument) {
    size_t length = wcslen(argument);
    for (wchar_t *p = list; (p = wcsstr(p, argument)); p += length) {
        if ((p != list && p[-1] != L' ') || (p[length] != L' ' && p[length] != 0)) continue;
        wchar_t *rest = p + length;
        while (*rest == L' ') rest++;
        memmove(p, rest, (wcslen(rest) + 1) * sizeof(wchar_t));
        return;
    }
}

/* Puts the arguments in [allow] on the list, which can't get longer than it was. Changes [allow]. */
static const char *extend_list(wchar_t *list, wchar_t *allow) {
    /* For other game stores and Epic's own broadcasts */
    static const wchar_t *const unused[] = {
        L"--rail_connect_to_railid", L"--rail_connect_cmd", L"-steamimportavailable", L"-livebroadcast", L"-replaysequencemode"
    };
    const size_t room = wcslen(list);
    size_t next = 0;
    wchar_t *state = NULL;
    for (wchar_t *argument = wcstok_s(allow, L" ", &state); argument; argument = wcstok_s(NULL, L" ", &state)) {
        if (has_argument(list, argument)) continue;
        while (wcslen(list) + 1 + wcslen(argument) > room) {
            if (next == sizeof(unused) / sizeof(*unused)) return "the game's list is full";
            remove_argument(list, unused[next++]);
        }
        wcscat(list, L" ");
        wcscat(list, argument);
    }
    for (size_t i = wcslen(list); i < room; i++) list[i] = L' ';
    list[room] = 0;
    return NULL;
}

/* The process has to be suspended. Returns "yes" or what went wrong, and the game can start either way. */
static const char *allow_arguments(HANDLE process, const char *allow_text) {
    char *base = image_base(process);
    IMAGE_DOS_HEADER dos;
    IMAGE_NT_HEADERS64 nt;
    if (!base || !read_memory(process, base, &dos, sizeof(dos)) || dos.e_magic != IMAGE_DOS_SIGNATURE ||
        !read_memory(process, base + dos.e_lfanew, &nt, sizeof(nt)) || nt.Signature != IMAGE_NT_SIGNATURE) {
        return "cannot read the game's program";
    }
    char *buffer = (char *) malloc(SCAN_CHUNK);
    wchar_t *allow = utf8_to_wide(allow_text);
    char *found = NULL;
    const char *headers = base + dos.e_lfanew + offsetof(IMAGE_NT_HEADERS64, OptionalHeader) + nt.FileHeader.SizeOfOptionalHeader;
    for (int i = 0; buffer && !found && i < nt.FileHeader.NumberOfSections; i++) {
        IMAGE_SECTION_HEADER section;
        if (!read_memory(process, headers + i * sizeof(section), &section, sizeof(section))) break;
        if (section.Characteristics & IMAGE_SCN_MEM_EXECUTE) continue;
        size_t size = section.Misc.VirtualSize < section.SizeOfRawData ? section.Misc.VirtualSize : section.SizeOfRawData;
        found = find_list(process, base + section.VirtualAddress, size, buffer);
    }
    const char *problem = NULL;
    wchar_t *list = (wchar_t *) buffer;
    SIZE_T read = 0;
    if (!found || !allow) {
        problem = "the game has no list that we know";
    } else {
        ReadProcessMemory(process, found, list, MAX_LIST * sizeof(wchar_t), &read);
        size_t length = wcsnlen(list, read / sizeof(wchar_t));
        if (length == read / sizeof(wchar_t)) {
            problem = "the game's list has no end";
        } else {
            problem = extend_list(list, allow);
        }
        if (!problem) {
            DWORD protection;
            SIZE_T size = length * sizeof(wchar_t);
            if (!VirtualProtectEx(process, found, size, PAGE_READWRITE, &protection) ||
                !WriteProcessMemory(process, found, list, size, NULL)) {
                problem = "cannot change the game's list";
            }
            VirtualProtectEx(process, found, size, protection, &protection);
        }
    }
    free(buffer);
    free(allow);
    return problem ? problem : "yes";
}

static void command_launch(char **f, int n) {
    if (n < 6) { emit3("error", n > 1 ? f[1] : "", "launch needs ID FLAGS EXE CWD CMDLINE"); return; }
    const char *id = f[1];
    int suspended = strchr(f[2], 's') != NULL;
    EnterCriticalSection(&g_children_lock);
    if (find_child(id)) {
        LeaveCriticalSection(&g_children_lock);
        emit3("error", id, "id already in use");
        return;
    }
    Child *child = allocate_child(id);
    LeaveCriticalSection(&g_children_lock);
    if (!child) { emit3("error", id, "too many processes"); return; }

    HANDLE out_read = NULL, out_write = NULL, err_read = NULL, err_write = NULL;
    if (!create_pipe(&out_read, &out_write) || !create_pipe(&err_read, &err_write)) {
        emit_error(id, "cannot create pipes");
        child->used = 0;
        return;
    }
    SECURITY_ATTRIBUTES sa = {sizeof(sa), NULL, TRUE};
    HANDLE nul = CreateFileW(L"NUL", GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, &sa, OPEN_EXISTING, 0, NULL);

    wchar_t *exe = utf8_to_wide(f[3]);
    wchar_t *cwd = f[4][0] ? utf8_to_wide(f[4]) : NULL;
    wchar_t *cmd = utf8_to_wide(f[5]);

    STARTUPINFOW si;
    memset(&si, 0, sizeof(si));
    si.cb = sizeof(si);
    si.lpDesktop = g_desktop;
    si.dwFlags = STARTF_USESTDHANDLES;
    si.hStdInput = nul;
    si.hStdOutput = out_write;
    si.hStdError = err_write;
    PROCESS_INFORMATION pi;
    memset(&pi, 0, sizeof(pi));

    vlog("launching %s: exe=%s cwd=%s cmd=%s suspended=%d", id, f[3], f[4], f[5], suspended);
    BOOL created = CreateProcessW(exe, cmd, NULL, NULL, TRUE, CREATE_SUSPENDED | CREATE_UNICODE_ENVIRONMENT, NULL, cwd, &si, &pi);
    DWORD create_error = GetLastError();
    free(exe);
    free(cwd);
    free(cmd);
    CloseHandle(out_write);
    CloseHandle(err_write);
    if (nul != INVALID_HANDLE_VALUE) CloseHandle(nul);
    if (!created) {
        CloseHandle(out_read);
        CloseHandle(err_read);
        child->used = 0;
        SetLastError(create_error);
        emit_error(id, "CreateProcess failed");
        return;
    }

    if (!AssignProcessToJobObject(g_job, pi.hProcess)) {
        vlog("cannot assign %s to the job object (error %lu)", id, (unsigned long) GetLastError());
    }

    child->process = pi.hProcess;
    child->thread = pi.hThread;
    child->pid = pi.dwProcessId;
    child->suspended_at_start = suspended;

    ReaderArgs *out_args = (ReaderArgs *) malloc(sizeof(ReaderArgs));
    ReaderArgs *err_args = (ReaderArgs *) malloc(sizeof(ReaderArgs));
    out_args->child = child; out_args->pipe = out_read; out_args->kind = "out";
    err_args->child = child; err_args->pipe = err_read; err_args->kind = "err";
    child->out_reader = CreateThread(NULL, 0, reader_thread, out_args, 0, NULL);
    child->err_reader = CreateThread(NULL, 0, reader_thread, err_args, 0, NULL);

    char pid_text[32];
    snprintf(pid_text, sizeof(pid_text), "%lu", (unsigned long) pi.dwProcessId);
    const char *allowed = n > 6 && f[6][0] ? allow_arguments(pi.hProcess, f[6]) : "";
    const char *started[] = {"started", id, pid_text, allowed};
    emit_fields(4, started, NULL);

    if (!suspended) {
        ResumeThread(pi.hThread);
    }
    CloseHandle(CreateThread(NULL, 0, exit_thread, child, 0, NULL));
}

static void command_inject(char **f, int n) {
    if (n < 3) { emit3("error", n > 1 ? f[1] : "", "inject needs ID DLL"); return; }
    const char *id = f[1];
    EnterCriticalSection(&g_children_lock);
    Child *child = find_child(id);
    HANDLE process = NULL;
    if (child) DuplicateHandle(GetCurrentProcess(), child->process, GetCurrentProcess(), &process, 0, FALSE, DUPLICATE_SAME_ACCESS);
    LeaveCriticalSection(&g_children_lock);
    if (!process) { emit3("error", id, "no such process"); return; }

    wchar_t *dll = utf8_to_wide(f[2]);
    if (!dll) { CloseHandle(process); emit3("error", id, "invalid dll path"); return; }
    if (GetFileAttributesW(dll) == INVALID_FILE_ATTRIBUTES) {
        emit_error(id, "dll not found inside the prefix");
        free(dll);
        CloseHandle(process);
        return;
    }
    SIZE_T size = (wcslen(dll) + 1) * sizeof(wchar_t);
    LPVOID remote = VirtualAllocEx(process, NULL, size, MEM_COMMIT | MEM_RESERVE, PAGE_READWRITE);
    if (!remote) {
        emit_error(id, "VirtualAllocEx failed");
        free(dll);
        CloseHandle(process);
        return;
    }
    if (!WriteProcessMemory(process, remote, dll, size, NULL)) {
        emit_error(id, "WriteProcessMemory failed");
        free(dll);
        CloseHandle(process);
        return;
    }
    free(dll);
    FARPROC load_library = GetProcAddress(GetModuleHandleW(L"kernel32.dll"), "LoadLibraryW");
    vlog("injecting %s into %s", f[2], id);
    HANDLE thread = CreateRemoteThread(process, NULL, 0, (LPTHREAD_START_ROUTINE) load_library, remote, 0, NULL);
    if (!thread) {
        emit_error(id, "CreateRemoteThread failed");
        CloseHandle(process);
        return;
    }
    DWORD wait = WaitForSingleObject(thread, 15000);
    if (wait == WAIT_TIMEOUT) {
        /* DllMain is still running: the load is in progress, report success. */
        vlog("LoadLibraryW for %s is still running after 15s", id);
        emit3("injected", id, "pending");
    } else {
        DWORD module = 0;
        GetExitCodeThread(thread, &module);
        VirtualFreeEx(process, remote, 0, MEM_RELEASE);
        /* When the game exits meanwhile, its exit code ends up in the thread's, such as 0xc00000bb. A module
         * always starts at a multiple of 64 KB. */
        if ((module & 0xFFFF) != 0) {
            emit3("error", id, "the game closed while it was loading");
        } else if (module == 0) {
            emit3("error", id, "LoadLibraryW returned NULL in the target process (dll failed to load)");
        } else {
            char module_text[32];
            snprintf(module_text, sizeof(module_text), "0x%lx", (unsigned long) module);
            emit3("injected", id, module_text);
        }
    }
    CloseHandle(thread);
    CloseHandle(process);
}

static void command_simple(char **f, int n) {
    if (n < 2) { emit3("error", "", "missing ID"); return; }
    const char *verb = f[0];
    const char *id = f[1];
    EnterCriticalSection(&g_children_lock);
    Child *child = find_child(id);
    int ok = 0;
    if (!child) {
        LeaveCriticalSection(&g_children_lock);
        emit3("error", id, "no such process");
        return;
    }
    if (strcmp(verb, "kill") == 0) {
        ok = TerminateProcess(child->process, 1);
    } else if (strcmp(verb, "suspend") == 0) {
        ok = g_nt_suspend && g_nt_suspend(child->process) == 0;
    } else if (strcmp(verb, "resume") == 0) {
        if (child->suspended_at_start && child->thread) {
            ok = ResumeThread(child->thread) != (DWORD) -1;
            child->suspended_at_start = 0;
        } else {
            ok = g_nt_resume && g_nt_resume(child->process) == 0;
        }
    }
    LeaveCriticalSection(&g_children_lock);
    if (ok) {
        const char *fields[] = {"ok", id, verb};
        emit_fields(3, fields, NULL);
    } else {
        emit_error(id, verb);
    }
}

static void command_setenv(char **f, int n) {
    if (n < 3) { emit3("error", "", "setenv needs NAME VALUE"); return; }
    wchar_t *name = utf8_to_wide(f[1]);
    wchar_t *value = utf8_to_wide(f[2]);
    SetEnvironmentVariableW(name, value);
    free(name);
    free(value);
    emit3("ok", "setenv", f[1]);
}

/* ---------- main loop ---------- */

static void kill_everything(void) {
    TerminateJobObject(g_job, 1);
}

static BOOL WINAPI console_handler(DWORD type) {
    (void) type;
    kill_everything();
    return FALSE;
}

/*
 * Without a display Wine refuses to make windows, and the game makes one even
 * with -nullrhi. Wine's "null" driver makes them without showing them. Wine
 * reads which driver to use when a desktop starts, and the prefix's own one can
 * be running already, so this starts another. The setting is taken back
 * afterwards, since the prefix may be used with a display next time.
 */
static DWORD WINAPI hidden_desktop_thread(LPVOID unused) {
    (void) unused;
    const wchar_t *key = L"Software\\Wine\\Drivers";
    RegSetKeyValueW(HKEY_CURRENT_USER, key, L"Graphics", REG_SZ, L"null", sizeof(L"null"));
    HDESK desktop = CreateDesktopW(L"fish", NULL, NULL, 0, GENERIC_ALL, NULL);
    if (desktop && SetThreadDesktop(desktop)) {
        GetDesktopWindow(); /* Starts it. Its handle stays open, which keeps it. */
        g_desktop = L"winsta0\\fish";
    }
    vlog("hidden desktop: %s (error %lu)", g_desktop ? "yes" : "no", (unsigned long) GetLastError());
    RegDeleteKeyValueW(HKEY_CURRENT_USER, key, L"Graphics");
    return 0;
}

int main(int argc, char **argv) {
    const char *port = NULL;
    const char *token = "";
    int no_display = 0;
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "-v") == 0) g_verbose = 1;
        else if (strcmp(argv[i], "-n") == 0) no_display = 1;
        else if (strcmp(argv[i], "-p") == 0 && i + 1 < argc) port = argv[++i];
        else if (strcmp(argv[i], "-t") == 0 && i + 1 < argc) token = argv[++i];
    }
    if (!port) {
        fprintf(stderr, "usage: fish-broker.exe -p PORT -t TOKEN [-n] [-v]\n");
        return 2;
    }
    InitializeCriticalSection(&g_out_lock);
    InitializeCriticalSection(&g_children_lock);

    WSADATA wsa;
    if (WSAStartup(MAKEWORD(2, 2), &wsa) != 0) {
        fprintf(stderr, "[fish-broker] WSAStartup failed\n");
        return 1;
    }
    g_socket = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
    struct sockaddr_in address;
    memset(&address, 0, sizeof(address));
    address.sin_family = AF_INET;
    address.sin_port = htons((u_short) atoi(port));
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (g_socket == INVALID_SOCKET || connect(g_socket, (struct sockaddr *) &address, sizeof(address)) != 0) {
        fprintf(stderr, "[fish-broker] cannot connect to the launcher on port %s (error %d)\n", port, WSAGetLastError());
        return 1;
    }
    int no_delay = 1;
    setsockopt(g_socket, IPPROTO_TCP, TCP_NODELAY, (const char *) &no_delay, sizeof(no_delay));

    HMODULE ntdll = GetModuleHandleW(L"ntdll.dll");
    g_nt_suspend = (NtProcessFn) GetProcAddress(ntdll, "NtSuspendProcess");
    g_nt_resume = (NtProcessFn) GetProcAddress(ntdll, "NtResumeProcess");
    g_nt_query = (NtQueryFn) GetProcAddress(ntdll, "NtQueryInformationProcess");

    g_job = CreateJobObjectW(NULL, NULL);
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits;
    memset(&limits, 0, sizeof(limits));
    limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    SetInformationJobObject(g_job, JobObjectExtendedLimitInformation, &limits, sizeof(limits));
    SetConsoleCtrlHandler(console_handler, TRUE);

    if (no_display) {
        HANDLE thread = CreateThread(NULL, 0, hidden_desktop_thread, NULL, 0, NULL);
        WaitForSingleObject(thread, 60000);
        CloseHandle(thread);
    }

    emit3("hello", token, BROKER_VERSION);
    vlog("connected to the launcher on port %s", port);

    char *line = (char *) malloc(MAX_LINE);
    size_t used = 0;
    char chunk[4096];
    int read;
    int quit = 0;
    while (!quit && (read = recv(g_socket, chunk, sizeof(chunk), 0)) > 0) {
        for (int i = 0; i < read && !quit; i++) {
            char c = chunk[i];
            if (c != '\n') {
                if (c != '\r' && used < MAX_LINE - 1) line[used++] = c;
                continue;
            }
            line[used] = 0;
            used = 0;
            char *fields[8];
            int n = split_fields(line, fields, 8);
            if (n == 0 || fields[0][0] == 0) continue;
            if (strcmp(fields[0], "ping") == 0) emit2("pong", BROKER_VERSION);
            else if (strcmp(fields[0], "setenv") == 0) command_setenv(fields, n);
            else if (strcmp(fields[0], "launch") == 0) command_launch(fields, n);
            else if (strcmp(fields[0], "inject") == 0) command_inject(fields, n);
            else if (strcmp(fields[0], "kill") == 0 || strcmp(fields[0], "suspend") == 0 || strcmp(fields[0], "resume") == 0) command_simple(fields, n);
            else if (strcmp(fields[0], "quit") == 0) quit = 1;
            else emit3("error", "", "unknown command");
        }
    }
    vlog("shutting down");
    kill_everything();
    closesocket(g_socket);
    free(line);
    return 0;
}
