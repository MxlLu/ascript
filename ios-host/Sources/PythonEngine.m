#import "PythonEngine.h"
#import <Python/Python.h>

static PythonEngine *gPythonEngineInstance = nil;

// Notification names for WebWindow bridging (handled in Swift by WebWindowManager)
static NSString * const kWebWindowOpenNotification = @"IOSAgentWebWindowOpen";
static NSString * const kWebWindowCloseNotification = @"IOSAgentWebWindowClose";
static NSString * const kWebWindowEvalJSNotification = @"IOSAgentWebWindowEvalJS";

@interface PythonEngine ()
@property (nonatomic, assign, readwrite) BOOL isInitialized;
@property (nonatomic, assign, readwrite) BOOL isRunning;
@property (nonatomic, copy, readwrite) NSString *pythonVersion;
@property (nonatomic, assign) BOOL shouldStop;
@property (nonatomic, assign) unsigned long runningThreadIdent;
@property (nonatomic, copy) NSString *currentScriptName;
@property (nonatomic, strong) NSMutableArray<NSString *> *logs;
@property (nonatomic, strong) NSMutableArray<NSDictionary<NSString *, NSString *> *> *webWindowEventQueue;
@property (nonatomic, strong) NSLock *stateLock;
@property (nonatomic, strong) dispatch_queue_t execQueue;
- (BOOL)checkShouldStop;
- (nullable NSDictionary<NSString *, NSString *> *)popWebWindowEvent;
@end

#pragma mark - Built-in C Extension Module: _iosagent_bridge

static PyObject *bridge_log(PyObject *self, PyObject *args) {
    (void)self;
    const char *msg = NULL;
    if (!PyArg_ParseTuple(args, "s", &msg)) {
        return NULL;
    }
    if (msg && gPythonEngineInstance) {
        NSString *str = [NSString stringWithUTF8String:msg];
        if (str) {
            [gPythonEngineInstance appendLog:str];
        }
    }
    Py_RETURN_NONE;
}

static PyObject *bridge_should_stop(PyObject *self, PyObject *args) {
    (void)self;
    (void)args;
    if (gPythonEngineInstance && [gPythonEngineInstance checkShouldStop]) {
        Py_RETURN_TRUE;
    }
    Py_RETURN_FALSE;
}

static PyObject *bridge_open_webwindow(PyObject *self, PyObject *args) {
    (void)self;
    const char *htmlPath = NULL;
    const char *title = "";
    if (!PyArg_ParseTuple(args, "s|s", &htmlPath, &title)) {
        return NULL;
    }
    NSString *pathStr = htmlPath ? [NSString stringWithUTF8String:htmlPath] : @"";
    NSString *titleStr = title ? [NSString stringWithUTF8String:title] : @"WebWindow";
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:kWebWindowOpenNotification
                                                            object:nil
                                                          userInfo:@{@"path": pathStr, @"title": titleStr}];
    });
    Py_RETURN_TRUE;
}

static PyObject *bridge_close_webwindow(PyObject *self, PyObject *args) {
    (void)self;
    (void)args;
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:kWebWindowCloseNotification object:nil];
    });
    Py_RETURN_TRUE;
}

static PyObject *bridge_eval_js(PyObject *self, PyObject *args) {
    (void)self;
    const char *js = NULL;
    if (!PyArg_ParseTuple(args, "s", &js)) {
        return NULL;
    }
    NSString *jsStr = js ? [NSString stringWithUTF8String:js] : @"";
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter] postNotificationName:kWebWindowEvalJSNotification
                                                            object:nil
                                                          userInfo:@{@"js": jsStr}];
    });
    Py_RETURN_TRUE;
}

static PyObject *bridge_poll_webwindow_event(PyObject *self, PyObject *args) {
    (void)self;
    (void)args;
    NSDictionary<NSString *, NSString *> *ev = gPythonEngineInstance ? [gPythonEngineInstance popWebWindowEvent] : nil;
    if (!ev) {
        Py_RETURN_NONE;
    }
    NSString *k = ev[@"k"] ?: @"";
    NSString *v = ev[@"v"] ?: @"";
    return Py_BuildValue("(ss)", k.UTF8String, v.UTF8String);
}

static PyMethodDef BridgeMethods[] = {
    {"log", bridge_log, METH_VARARGS, "Append log line to host console"},
    {"should_stop", bridge_should_stop, METH_NOARGS, "Return True if stop requested"},
    {"open_webwindow", bridge_open_webwindow, METH_VARARGS, "Show native WKWebView panel"},
    {"close_webwindow", bridge_close_webwindow, METH_NOARGS, "Close native WKWebView panel"},
    {"eval_js", bridge_eval_js, METH_VARARGS, "Evaluate JS inside WebWindow"},
    {"poll_webwindow_event", bridge_poll_webwindow_event, METH_NOARGS, "Pop queued JS->Python tunnel event"},
    {NULL, NULL, 0, NULL}
};

static struct PyModuleDef bridgeModuleDef = {
    PyModuleDef_HEAD_INIT,
    "_iosagent_bridge",
    "Native iOS Host Bridge for Embedded CPython",
    -1,
    BridgeMethods
};

static PyObject *PyInit__iosagent_bridge(void) {
    return PyModule_Create(&bridgeModuleDef);
}

#pragma mark - PythonEngine Implementation

@implementation PythonEngine

+ (instancetype)sharedEngine {
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        gPythonEngineInstance = [[PythonEngine alloc] init];
    });
    return gPythonEngineInstance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _logs = [NSMutableArray array];
        _webWindowEventQueue = [NSMutableArray array];
        _stateLock = [[NSLock alloc] init];
        _execQueue = dispatch_queue_create("com.iosagent.host.python.exec", DISPATCH_QUEUE_SERIAL);
        _pythonVersion = [NSString stringWithUTF8String:Py_GetVersion()] ?: @"3.12";
        _currentScriptName = @"";

        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(handleWebWindowIncomingEvent:)
                                                     name:@"IOSAgentWebWindowTunnelEvent"
                                                   object:nil];
    }
    return self;
}

- (void)handleWebWindowIncomingEvent:(NSNotification *)note {
    NSDictionary *info = note.userInfo;
    if (!info) return;
    NSString *k = [NSString stringWithFormat:@"%@", info[@"k"] ?: @""];
    NSString *v = [NSString stringWithFormat:@"%@", info[@"v"] ?: @""];
    [self.stateLock lock];
    [self.webWindowEventQueue addObject:@{@"k": k, @"v": v}];
    [self.stateLock unlock];
}

- (nullable NSDictionary<NSString *, NSString *> *)popWebWindowEvent {
    [self.stateLock lock];
    NSDictionary<NSString *, NSString *> *first = nil;
    if (self.webWindowEventQueue.count > 0) {
        first = self.webWindowEventQueue.firstObject;
        [self.webWindowEventQueue removeObjectAtIndex:0];
    }
    [self.stateLock unlock];
    return first;
}

- (BOOL)checkShouldStop {
    [self.stateLock lock];
    BOOL stop = self.shouldStop;
    [self.stateLock unlock];
    return stop;
}

- (void)appendLog:(NSString *)line {
    if (!line || line.length == 0) return;
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"HH:mm:ss";
    NSString *ts = [fmt stringFromDate:[NSDate date]];

    // 按行拆开，保留清晰时间戳
    NSArray<NSString *> *parts = [line componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]];
    [self.stateLock lock];
    for (NSString *part in parts) {
        if (part.length == 0) continue;
        [self.logs addObject:[NSString stringWithFormat:@"[%@] %@", ts, part]];
    }
    if (self.logs.count > 600) {
        [self.logs removeObjectsInRange:NSMakeRange(0, self.logs.count - 600)];
    }
    [self.stateLock unlock];
}

- (void)clearLogs {
    [self.stateLock lock];
    [self.logs removeAllObjects];
    [self.stateLock unlock];
}

- (NSDictionary<NSString *, id> *)statusSnapshot {
    [self.stateLock lock];
    NSDictionary *snap = @{
        @"running": @(self.isRunning),
        @"initialized": @(self.isInitialized),
        @"python_version": self.pythonVersion ?: @"3.12",
        @"script": self.currentScriptName ?: @"",
        @"logs": [self.logs copy]
    };
    [self.stateLock unlock];
    return snap;
}

- (BOOL)ensureInitialized:(NSError * _Nullable * _Nullable)error {
    [self.stateLock lock];
    if (self.isInitialized) {
        [self.stateLock unlock];
        return YES;
    }
    [self.stateLock unlock];

    NSString *resPath = [[NSBundle mainBundle] resourcePath];
    NSString *pythonHome = [resPath stringByAppendingPathComponent:@"python"];
    NSString *stdlib = [pythonHome stringByAppendingPathComponent:@"lib/python3.12"];
    NSString *dynload = [stdlib stringByAppendingPathComponent:@"lib-dynload"];
    NSString *sitePackages = [resPath stringByAppendingPathComponent:@"site-packages"];

    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:stdlib]) {
        // 兼容直接打包在 Resources/python-stdlib 路径
        NSString *altStdlib = [resPath stringByAppendingPathComponent:@"python-stdlib"];
        if ([fm fileExistsAtPath:altStdlib]) {
            stdlib = altStdlib;
            dynload = [altStdlib stringByAppendingPathComponent:@"lib-dynload"];
            pythonHome = resPath;
        }
    }

    NSString *pyPath = [NSString stringWithFormat:@"%@:%@:%@", stdlib, dynload, sitePackages];
    setenv("PYTHONHOME", pythonHome.UTF8String, 1);
    setenv("PYTHONPATH", pyPath.UTF8String, 1);
    setenv("PYTHONUNBUFFERED", "1", 1);
    setenv("PYTHONDONTWRITEBYTECODE", "1", 1);

    PyImport_AppendInittab("_iosagent_bridge", PyInit__iosagent_bridge);

    PyConfig config;
    PyConfig_InitPythonConfig(&config);
    config.use_environment = 1;
    config.write_bytecode = 0;
    config.install_signal_handlers = 0;
    PyConfig_SetBytesString(&config, &config.home, pythonHome.UTF8String);
    PyConfig_SetBytesString(&config, &config.pythonpath_env, pyPath.UTF8String);

    PyStatus status = Py_InitializeFromConfig(&config);
    PyConfig_Clear(&config);

    if (PyStatus_Exception(status)) {
        NSString *errMsg = status.err_msg ? [NSString stringWithUTF8String:status.err_msg] : @"Py_InitializeFromConfig 失败";
        if (error) {
            *error = [NSError errorWithDomain:@"PythonEngine"
                                         code:500
                                     userInfo:@{NSLocalizedDescriptionKey: errMsg}];
        }
        return NO;
    }

    // 注入 stdout/stderr 重定向到 _iosagent_bridge.log
    const char *bootstrapPy =
        "import sys, _iosagent_bridge\n"
        "class _HostStream:\n"
        "    def __init__(self, prefix=''):\n"
        "        self._prefix = prefix\n"
        "        self._buf = ''\n"
        "    def write(self, s):\n"
        "        if not s: return 0\n"
        "        self._buf += str(s)\n"
        "        while '\\n' in self._buf:\n"
        "            line, self._buf = self._buf.split('\\n', 1)\n"
        "            if line:\n"
        "                _iosagent_bridge.log(self._prefix + line)\n"
        "        return len(s)\n"
        "    def flush(self):\n"
        "        if self._buf:\n"
        "            _iosagent_bridge.log(self._prefix + self._buf)\n"
        "            self._buf = ''\n"
        "sys.stdout = _HostStream('')\n"
        "sys.stderr = _HostStream('[ERR] ')\n";
    PyRun_SimpleString(bootstrapPy);

    // 释放主线程 GIL，后续由后台执行线程按需获取
    PyEval_SaveThread();

    [self.stateLock lock];
    self.isInitialized = YES;
    [self.stateLock unlock];

    [self appendLog:[NSString stringWithFormat:@"[系统] Python %@ 运行时初始化成功", self.pythonVersion]];
    return YES;
}

- (NSDictionary<NSString *, id> *)runProjectAtPath:(NSString *)projectDir
                                         entryFile:(NSString *)entryRelativePath
                                       projectName:(NSString *)projectName {
    NSString *fullPath = [projectDir stringByAppendingPathComponent:entryRelativePath];
    NSError *readErr = nil;
    NSString *code = [NSString stringWithContentsOfFile:fullPath encoding:NSUTF8StringEncoding error:&readErr];
    if (!code) {
        return @{@"ok": @NO, @"message": readErr.localizedDescription ?: @"无法读取入口脚本文件"};
    }
    return [self runCode:code projectDir:projectDir displayName:[NSString stringWithFormat:@"%@/%@", projectName, entryRelativePath]];
}

- (NSDictionary<NSString *, id> *)runCode:(NSString *)code
                               projectDir:(NSString *)projectDir
                              displayName:(NSString *)displayName {
    NSError *initErr = nil;
    if (![self ensureInitialized:&initErr]) {
        return @{@"ok": @NO, @"message": initErr.localizedDescription ?: @"Python 运行时初始化失败"};
    }

    [self.stateLock lock];
    if (self.isRunning) {
        [self.stateLock unlock];
        return @{@"ok": @NO, @"message": @"已有脚本正在运行，请先点击停止"};
    }
    self.isRunning = YES;
    self.shouldStop = NO;
    self.currentScriptName = displayName ?: @"__init__.py";
    [self.logs removeAllObjects];
    [self.webWindowEventQueue removeAllObjects];
    [self.stateLock unlock];

    [self appendLog:[NSString stringWithFormat:@"▶ 开始运行 Python 脚本: %@", displayName]];

    dispatch_async(self.execQueue, ^{
        PyGILState_STATE gstate = PyGILState_Ensure();
        unsigned long tid = PyThread_get_thread_ident();

        [self.stateLock lock];
        self.runningThreadIdent = tid;
        [self.stateLock unlock];

        @try {
            // 设置当前工程目录环境（供 ascript.ios.system.R 解析 res/img & res/ui）
            setenv("ASCRIPT_PROJECT_DIR", projectDir.UTF8String, 1);
            setenv("ASCRIPT_HOST_URL", "http://127.0.0.1:8765", 1);

            PyObject *globals = PyDict_New();
            PyDict_SetItemString(globals, "__builtins__", PyEval_GetBuiltins());
            PyDict_SetItemString(globals, "__name__", PyUnicode_FromString("__main__"));
            NSString *fileLabel = [projectDir stringByAppendingPathComponent:@"__init__.py"];
            PyDict_SetItemString(globals, "__file__", PyUnicode_FromString(fileLabel.UTF8String));

            // 将当前工程目录同步写入 Python 的 os.environ（C setenv 在 import os 之后不会刷新 os.environ）
            NSString *prep = [NSString stringWithFormat:
                @"import os, sys\n"
                 "pdir = %@\n"
                 "os.environ['ASCRIPT_PROJECT_DIR'] = pdir\n"
                 "os.environ['ASCRIPT_HOST_URL'] = 'http://127.0.0.1:8765'\n"
                 "if pdir not in sys.path: sys.path.insert(0, pdir)\n"
                 "try:\n"
                 "    os.chdir(pdir)\n"
                 "except Exception:\n"
                 "    pass\n",
                [self pythonQuotedString:projectDir]];
            PyRun_String(prep.UTF8String, Py_file_input, globals, globals);
            if (PyErr_Occurred()) {
                PyErr_Print();
                PyErr_Clear();
            }

            // 编译并运行用户 Python 脚本
            PyObject *compiled = Py_CompileString(code.UTF8String, displayName.UTF8String, Py_file_input);
            if (!compiled) {
                PyErr_Print();
                PyErr_Clear();
            } else {
                PyObject *res = PyEval_EvalCode(compiled, globals, globals);
                if (!res) {
                    if (PyErr_ExceptionMatches(PyExc_SystemExit) || PyErr_ExceptionMatches(PyExc_KeyboardInterrupt)) {
                        PyErr_Clear();
                        [self appendLog:@"■ 脚本已退出"];
                    } else {
                        PyErr_Print();
                        PyErr_Clear();
                    }
                } else {
                    Py_DECREF(res);
                }
                Py_DECREF(compiled);
            }

            // 刷新 stdout/stderr 缓冲
            PyRun_SimpleString("import sys; sys.stdout.flush(); sys.stderr.flush()");
            Py_DECREF(globals);
        } @catch (NSException *ex) {
            [self appendLog:[NSString stringWithFormat:@"[NATIVE ERR] %@: %@", ex.name, ex.reason]];
        } @finally {
            [self.stateLock lock];
            BOOL stopped = self.shouldStop;
            self.runningThreadIdent = 0;
            self.isRunning = NO;
            self.shouldStop = NO;
            [self.stateLock unlock];

            PyGILState_Release(gstate);
            [self appendLog:stopped ? @"■ 脚本已手动停止" : @"✓ Python 脚本运行结束"];
        }
    });

    return @{@"ok": @YES, @"message": @"Python 脚本已启动"};
}

- (NSString *)pythonQuotedString:(NSString *)str {
    NSData *data = [NSJSONSerialization dataWithJSONObject:@[str ?: @""] options:NSJSONWritingWithoutEscapingSlashes error:nil];
    if (!data) return @"''";
    NSString *arr = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    if (arr.length >= 2) {
        return [arr substringWithRange:NSMakeRange(1, arr.length - 2)];
    }
    return @"''";
}

- (void)stop {
    [self.stateLock lock];
    BOOL running = self.isRunning;
    unsigned long tid = self.runningThreadIdent;
    self.shouldStop = YES;
    [self.stateLock unlock];

    if (!running) return;
    [self appendLog:@"收到停止信号，正在中断 Python 脚本..."];

    if (tid != 0 && self.isInitialized) {
        dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
            PyGILState_STATE gstate = PyGILState_Ensure();
            PyThreadState_SetAsyncExc(tid, PyExc_KeyboardInterrupt);
            PyGILState_Release(gstate);
        });
    }
}

@end
