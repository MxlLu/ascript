#import "AutomationEngine.h"
#import <dlfcn.h>
#import <math.h>
#import <objc/runtime.h>
#import <objc/message.h>

@interface AutomationEngine ()
@property (nonatomic, assign, readwrite) BOOL ddiMounted;
@property (nonatomic, assign, readwrite) BOOL automationActive;
@property (nonatomic, copy, readwrite, nullable) NSString *lastErrorMessage;
@property (nonatomic, copy, nullable) NSString *detectedDDIRoot;
@property (nonatomic, strong) NSMutableDictionary<NSString *, NSString *> *loadedFrameworks;
@property (nonatomic, strong, nullable) id daemonSession;
@property (nonatomic, strong, nullable) id axClient;
@property (nonatomic, strong, nullable) id eventSynthesizer;
@end

@implementation AutomationEngine

+ (instancetype)sharedEngine {
    static AutomationEngine *instance = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        instance = [[AutomationEngine alloc] init];
    });
    return instance;
}

- (instancetype)init {
    self = [super init];
    if (self) {
        _loadedFrameworks = [NSMutableDictionary dictionary];
        [self detectDDIRoot];
    }
    return self;
}

#pragma mark - DDI Detection & Dynamic Loading

- (nullable NSString *)detectDDIRoot {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *candidates = @[
        @"/System/Developer",
        @"/Developer"
    ];
    for (NSString *root in candidates) {
        NSString *privateDir = [root stringByAppendingPathComponent:@"Library/PrivateFrameworks"];
        NSString *frameworksDir = [root stringByAppendingPathComponent:@"Library/Frameworks"];
        if ([fm fileExistsAtPath:privateDir] || [fm fileExistsAtPath:frameworksDir]) {
            self.detectedDDIRoot = root;
            self.ddiMounted = YES;
            return root;
        }
    }
    self.detectedDDIRoot = nil;
    self.ddiMounted = NO;
    return nil;
}

- (BOOL)loadDDIFrameworks {
    NSString *root = [self detectDDIRoot];
    if (!root) {
        self.lastErrorMessage = @"未检测到 DeveloperDiskImage，请先在 Windows 运行激活工具挂载 DDI";
        return NO;
    }

    NSArray<NSString *> *relativePaths = @[
        @"Library/PrivateFrameworks/DTXConnectionServices.framework/DTXConnectionServices",
        @"Library/PrivateFrameworks/XCTAutomationSupport.framework/XCTAutomationSupport",
        @"Library/PrivateFrameworks/XCTestCore.framework/XCTestCore",
        @"Library/PrivateFrameworks/XCUIAutomation.framework/XCUIAutomation",
        @"Library/Frameworks/XCTest.framework/XCTest"
    ];

    NSUInteger loadedCount = 0;
    for (NSString *rel in relativePaths) {
        NSString *fullPath = [root stringByAppendingPathComponent:rel];
        if (![[NSFileManager defaultManager] fileExistsAtPath:fullPath]) {
            self.loadedFrameworks[rel] = @"not_present";
            continue;
        }
        void *handle = dlopen(fullPath.UTF8String, RTLD_NOW | RTLD_GLOBAL);
        if (handle != NULL) {
            self.loadedFrameworks[rel] = @"loaded";
            loadedCount += 1;
        } else {
            const char *err = dlerror();
            self.loadedFrameworks[rel] = err ? [NSString stringWithUTF8String:err] : @"dlopen_failed";
        }
    }

    if (loadedCount == 0) {
        self.lastErrorMessage = @"检测到 DDI 目录但动态加载框架失败（请确认签名与开发者模式状态）";
        return NO;
    }
    return YES;
}

- (NSDictionary<NSString *, NSNumber *> *)resolvedRuntimeClasses {
    NSArray<NSString *> *classNames = @[
        @"XCTRunnerDaemonSession",
        @"XCAXClient_iOS",
        @"XCSynthesizedEventRecord",
        @"XCPointerEventPath",
        @"XCUIScreen",
        @"XCUIDevice",
        @"XCUIApplication",
        @"XCAccessibilityElement"
    ];
    NSMutableDictionary<NSString *, NSNumber *> *result = [NSMutableDictionary dictionary];
    for (NSString *name in classNames) {
        result[name] = @(NSClassFromString(name) != Nil);
    }
    return result;
}

- (NSArray<NSString *> *)methodsForClassName:(NSString *)className {
    Class cls = NSClassFromString(className);
    if (!cls) return @[];
    NSMutableArray<NSString *> *list = [NSMutableArray array];

    unsigned int classCount = 0;
    Method *classMethods = class_copyMethodList(object_getClass(cls), &classCount);
    for (unsigned int i = 0; i < classCount; i++) {
        NSString *s = NSStringFromSelector(method_getName(classMethods[i]));
        [list addObject:[@"+" stringByAppendingString:s]];
    }
    if (classMethods) free(classMethods);

    unsigned int instCount = 0;
    Method *instMethods = class_copyMethodList(cls, &instCount);
    for (unsigned int i = 0; i < instCount; i++) {
        NSString *s = NSStringFromSelector(method_getName(instMethods[i]));
        [list addObject:[@"-" stringByAppendingString:s]];
    }
    if (instMethods) free(instMethods);
    return list;
}

- (NSDictionary<NSString *, NSArray<NSString *> *> *)inspectRuntimeMethods {
    NSArray<NSString *> *targets = @[
        @"XCTRunnerDaemonSession",
        @"XCAXClient_iOS",
        @"XCUIDevice",
        @"XCUIScreen"
    ];
    NSMutableDictionary<NSString *, NSArray<NSString *> *> *out = [NSMutableDictionary dictionary];
    for (NSString *name in targets) {
        NSArray<NSString *> *all = [self methodsForClassName:name];
        NSMutableArray<NSString *> *filtered = [NSMutableArray array];
        for (NSString *m in all) {
            NSString *low = m.lowercaseString;
            if ([low containsString:@"ax"] ||
                [low containsString:@"access"] ||
                [low containsString:@"snap"] ||
                [low containsString:@"app"] ||
                [low containsString:@"screen"] ||
                [low containsString:@"synth"] ||
                [low containsString:@"event"] ||
                [low containsString:@"auto"] ||
                [low containsString:@"shared"] ||
                [low containsString:@"type"] ||
                [low containsString:@"element"]) {
                [filtered addObject:m];
            }
        }
        out[name] = filtered;
    }
    return out;
}

- (NSDictionary<NSString *, id> *)probeStatus {
    [self detectDDIRoot];
    UIScreen *screen = [UIScreen mainScreen];
    return @{
        @"ddi_mounted": @(self.ddiMounted),
        @"ddi_root": self.detectedDDIRoot ?: [NSNull null],
        @"automation_active": @(self.automationActive),
        @"has_daemon_session": @(self.daemonSession != nil),
        @"has_ax_client": @(self.axClient != nil),
        @"has_event_synthesizer": @(self.eventSynthesizer != nil),
        @"loaded_frameworks": [self.loadedFrameworks copy],
        @"resolved_classes": [self resolvedRuntimeClasses],
        @"last_error": self.lastErrorMessage ?: [NSNull null],
        @"ios_version": [[UIDevice currentDevice] systemVersion] ?: @"unknown",
        @"device_name": [[UIDevice currentDevice] name] ?: @"iPhone",
        @"width_pt": @(screen.bounds.size.width),
        @"height_pt": @(screen.bounds.size.height),
        @"scale": @(screen.scale)
    };
}

#pragma mark - Multi-Path Client Resolution (iOS 15 ~ iOS 18+)

- (void)resolveAutomationClients {
    // 1. XCTRunnerDaemonSession
    if (!self.daemonSession) {
        Class sessionCls = NSClassFromString(@"XCTRunnerDaemonSession");
        if (sessionCls) {
            SEL sharedSel = NSSelectorFromString(@"sharedSession");
            if ([sessionCls respondsToSelector:sharedSel]) {
                self.daemonSession = ((id (*)(id, SEL))objc_msgSend)(sessionCls, sharedSel);
            }
        }
    }

    // 2. XCUIDevice.sharedDevice -> accessibilityInterface & eventSynthesizer (iOS 15/16/17/18 主通道)
    Class devCls = NSClassFromString(@"XCUIDevice");
    id sharedDev = nil;
    if (devCls) {
        SEL sharedDevSel = NSSelectorFromString(@"sharedDevice");
        if ([devCls respondsToSelector:sharedDevSel]) {
            sharedDev = ((id (*)(id, SEL))objc_msgSend)(devCls, sharedDevSel);
        }
    }

    if (sharedDev) {
        if (!self.axClient) {
            SEL axIfaceSel = NSSelectorFromString(@"accessibilityInterface");
            if ([sharedDev respondsToSelector:axIfaceSel]) {
                self.axClient = ((id (*)(id, SEL))objc_msgSend)(sharedDev, axIfaceSel);
            }
        }
        if (!self.eventSynthesizer) {
            SEL synthSel = NSSelectorFromString(@"eventSynthesizer");
            if ([sharedDev respondsToSelector:synthSel]) {
                self.eventSynthesizer = ((id (*)(id, SEL))objc_msgSend)(sharedDev, synthSel);
            }
        }
    }

    // 3. 兜底直接实例化 XCAXClient_iOS
    if (!self.axClient) {
        Class axCls = NSClassFromString(@"XCAXClient_iOS");
        if (axCls) {
            SEL sharedAxSel = NSSelectorFromString(@"sharedClient");
            if ([axCls respondsToSelector:sharedAxSel]) {
                self.axClient = ((id (*)(id, SEL))objc_msgSend)(axCls, sharedAxSel);
            }
            if (!self.axClient) {
                @try {
                    self.axClient = [[axCls alloc] init];
                } @catch (NSException *ignored) {
                    (void)ignored;
                }
            }
        }
    }

    // 尝试触发 axClient 加载无障碍（如存在 _loadAccessibility: 或 loadAccessibility:）
    if (self.axClient) {
        for (NSString *selName in @[@"_loadAccessibility:", @"loadAccessibility:"]) {
            SEL loadSel = NSSelectorFromString(selName);
            if ([self.axClient respondsToSelector:loadSel]) {
                @try {
                    NSError *loadErr = nil;
                    ((BOOL (*)(id, SEL, NSError **))objc_msgSend)(self.axClient, loadSel, &loadErr);
                } @catch (NSException *ignored) {
                    (void)ignored;
                }
                break;
            }
        }
    }
}

#pragma mark - Automation Mode Activation

- (void)activateAutomationModeWithCompletion:(void (^)(BOOL success, NSString *message))completion {
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        if (![self loadDDIFrameworks]) {
            NSString *msg = self.lastErrorMessage ?: @"DDI 加载失败";
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(NO, msg);
            });
            return;
        }

        @try {
            [self resolveAutomationClients];
            id session = self.daemonSession;

            if (!session) {
                self.lastErrorMessage = @"已加载 DDI 框架，但未找到 XCTRunnerDaemonSession";
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(NO, self.lastErrorMessage);
                });
                return;
            }

            SEL enableAsyncSel = NSSelectorFromString(@"enableAutomationModeWithReply:");
            SEL enableSyncSel = NSSelectorFromString(@"enableAutomationModeWithError:");

            if ([session respondsToSelector:enableAsyncSel]) {
                void (^replyBlock)(BOOL, NSError *) = ^(BOOL enabled, NSError * _Nullable err) {
                    self.automationActive = enabled;
                    if (enabled) {
                        [self resolveAutomationClients];
                        self.lastErrorMessage = nil;
                    } else {
                        self.lastErrorMessage = err.localizedDescription ?: @"Automation Mode 授权被拒绝或超时";
                    }
                    dispatch_async(dispatch_get_main_queue(), ^{
                        completion(enabled, enabled ? @"Automation Running 已激活，可拔掉 USB 线" : self.lastErrorMessage);
                    });
                };
                ((void (*)(id, SEL, id))objc_msgSend)(session, enableAsyncSel, replyBlock);
                return;
            }

            if ([session respondsToSelector:enableSyncSel]) {
                NSError *err = nil;
                BOOL enabled = ((BOOL (*)(id, SEL, NSError **))objc_msgSend)(session, enableSyncSel, &err);
                self.automationActive = enabled;
                if (enabled) {
                    [self resolveAutomationClients];
                    self.lastErrorMessage = nil;
                } else {
                    self.lastErrorMessage = err.localizedDescription ?: @"enableAutomationModeWithError 返回 NO";
                }
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(enabled, enabled ? @"Automation Running 已激活，可拔掉 USB 线" : self.lastErrorMessage);
                });
                return;
            }

            self.automationActive = (self.axClient != nil || self.eventSynthesizer != nil);
            self.lastErrorMessage = self.automationActive ? nil : @"未匹配到 enableAutomationMode selector";
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(self.automationActive, self.automationActive ? @"DDI 会话已就绪" : self.lastErrorMessage);
            });
        } @catch (NSException *exception) {
            self.automationActive = NO;
            self.lastErrorMessage = [NSString stringWithFormat:@"激活异常: %@ (%@)", exception.name, exception.reason];
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(NO, self.lastErrorMessage);
            });
        }
    });
}

#pragma mark - Touch, Gesture & Keyboard Synthesis

- (void)dispatchEventRecord:(id)eventRecord completion:(void (^)(BOOL success, NSString * _Nullable error))completion {
    if (!eventRecord) {
        completion(NO, @"构造 XCSynthesizedEventRecord 失败");
        return;
    }

    [self resolveAutomationClients];
    NSArray *candidates = @[
        self.eventSynthesizer ?: [NSNull null],
        self.daemonSession ?: [NSNull null],
        self.axClient ?: [NSNull null]
    ];

    SEL synthSel = NSSelectorFromString(@"synthesizeEvent:completion:");
    for (id obj in candidates) {
        if (obj == [NSNull null]) continue;
        if ([obj respondsToSelector:synthSel]) {
            void (^doneBlock)(NSError * _Nullable) = ^(NSError * _Nullable err) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (err) {
                        completion(NO, err.localizedDescription);
                    } else {
                        completion(YES, nil);
                    }
                });
            };
            ((void (*)(id, SEL, id, id))objc_msgSend)(obj, synthSel, eventRecord, doneBlock);
            return;
        }
    }

    completion(NO, @"未找到支持 synthesizeEvent:completion: 的合成器，请先激活 Agent 模式");
}

- (nullable id)buildEventRecordWithPath:(id)pointerPath {
    Class recordCls = NSClassFromString(@"XCSynthesizedEventRecord");
    if (!recordCls || !pointerPath) return nil;

    SEL initSel = NSSelectorFromString(@"initWithName:interfaceOrientation:");
    id record = [recordCls alloc];
    if ([record respondsToSelector:initSel]) {
        record = ((id (*)(id, SEL, NSString *, NSInteger))objc_msgSend)(record, initSel, @"agent_event", 1);
    } else {
        SEL simpleInit = NSSelectorFromString(@"initWithName:");
        if ([record respondsToSelector:simpleInit]) {
            record = ((id (*)(id, SEL, NSString *))objc_msgSend)(record, simpleInit, @"agent_event");
        } else {
            return nil;
        }
    }

    SEL addPathSel = NSSelectorFromString(@"addPointerEventPath:");
    if ([record respondsToSelector:addPathSel]) {
        ((void (*)(id, SEL, id))objc_msgSend)(record, addPathSel, pointerPath);
    }
    return record;
}

- (void)tapAtPoint:(CGPoint)point completion:(void (^)(BOOL success, NSString * _Nullable error))completion {
    @try {
        Class pathCls = NSClassFromString(@"XCPointerEventPath");
        if (!pathCls) {
            completion(NO, @"XCPointerEventPath 不可用，请先激活 Agent 模式");
            return;
        }
        SEL initTouchSel = NSSelectorFromString(@"initForTouchAtPoint:offset:");
        SEL liftUpSel = NSSelectorFromString(@"liftUpAtOffset:");
        id path = [pathCls alloc];
        if (![path respondsToSelector:initTouchSel] || ![path respondsToSelector:liftUpSel]) {
            completion(NO, @"XCPointerEventPath selector 不兼容当前 iOS 版本");
            return;
        }
        path = ((id (*)(id, SEL, CGPoint, double))objc_msgSend)(path, initTouchSel, point, 0.0);
        ((void (*)(id, SEL, double))objc_msgSend)(path, liftUpSel, 0.05);

        id record = [self buildEventRecordWithPath:path];
        [self dispatchEventRecord:record completion:completion];
    } @catch (NSException *exception) {
        completion(NO, exception.reason ?: @"tap 异常");
    }
}

- (void)longPressAtPoint:(CGPoint)point
                duration:(NSTimeInterval)duration
              completion:(void (^)(BOOL success, NSString * _Nullable error))completion {
    @try {
        Class pathCls = NSClassFromString(@"XCPointerEventPath");
        if (!pathCls) {
            completion(NO, @"XCPointerEventPath 不可用，请先激活 Agent 模式");
            return;
        }
        NSTimeInterval hold = MAX(0.2, MIN(duration, 10.0));
        SEL initTouchSel = NSSelectorFromString(@"initForTouchAtPoint:offset:");
        SEL liftUpSel = NSSelectorFromString(@"liftUpAtOffset:");
        id path = [pathCls alloc];
        if (![path respondsToSelector:initTouchSel] || ![path respondsToSelector:liftUpSel]) {
            completion(NO, @"XCPointerEventPath selector 不兼容当前 iOS 版本");
            return;
        }
        path = ((id (*)(id, SEL, CGPoint, double))objc_msgSend)(path, initTouchSel, point, 0.0);
        ((void (*)(id, SEL, double))objc_msgSend)(path, liftUpSel, hold);

        id record = [self buildEventRecordWithPath:path];
        [self dispatchEventRecord:record completion:completion];
    } @catch (NSException *exception) {
        completion(NO, exception.reason ?: @"longPress 异常");
    }
}

- (void)swipeFromPoint:(CGPoint)start
               toPoint:(CGPoint)end
              duration:(NSTimeInterval)duration
            completion:(void (^)(BOOL success, NSString * _Nullable error))completion {
    @try {
        Class pathCls = NSClassFromString(@"XCPointerEventPath");
        if (!pathCls) {
            completion(NO, @"XCPointerEventPath 不可用，请先激活 Agent 模式");
            return;
        }
        NSTimeInterval clamped = MAX(0.08, MIN(duration, 5.0));
        SEL initTouchSel = NSSelectorFromString(@"initForTouchAtPoint:offset:");
        SEL moveSel = NSSelectorFromString(@"moveToPoint:atOffset:");
        SEL liftUpSel = NSSelectorFromString(@"liftUpAtOffset:");

        id path = [pathCls alloc];
        if (![path respondsToSelector:initTouchSel] || ![path respondsToSelector:moveSel] || ![path respondsToSelector:liftUpSel]) {
            completion(NO, @"XCPointerEventPath 滑动 selector 不兼容当前 iOS 版本");
            return;
        }
        path = ((id (*)(id, SEL, CGPoint, double))objc_msgSend)(path, initTouchSel, start, 0.0);
        const int steps = 8;
        for (int i = 1; i <= steps; i++) {
            double t = (double)i / (double)steps;
            double eased = t < 0.5 ? (2.0 * t * t) : (1.0 - pow(-2.0 * t + 2.0, 2.0) / 2.0);
            CGPoint pt = CGPointMake(start.x + (end.x - start.x) * eased, start.y + (end.y - start.y) * eased);
            ((void (*)(id, SEL, CGPoint, double))objc_msgSend)(path, moveSel, pt, clamped * t);
        }
        ((void (*)(id, SEL, double))objc_msgSend)(path, liftUpSel, clamped + 0.03);

        id record = [self buildEventRecordWithPath:path];
        [self dispatchEventRecord:record completion:completion];
    } @catch (NSException *exception) {
        completion(NO, exception.reason ?: @"swipe 异常");
    }
}

- (void)typeText:(NSString *)text completion:(void (^)(BOOL success, NSString * _Nullable error))completion {
    @try {
        [self resolveAutomationClients];
        Class pathCls = NSClassFromString(@"XCPointerEventPath");
        if (pathCls) {
            SEL initTextSel = NSSelectorFromString(@"initForTextInput");
            SEL typeStrSel = NSSelectorFromString(@"typeText:atOffset:typingSpeed:shouldRedact:");
            id path = [pathCls alloc];
            if ([path respondsToSelector:initTextSel] && [path respondsToSelector:typeStrSel]) {
                path = ((id (*)(id, SEL))objc_msgSend)(path, initTextSel);
                ((void (*)(id, SEL, NSString *, double, NSUInteger, BOOL))objc_msgSend)(path, typeStrSel, text, 0.0, 60, NO);
                id record = [self buildEventRecordWithPath:path];
                [self dispatchEventRecord:record completion:completion];
                return;
            }
        }
        // 兜底：写入剪贴板
        dispatch_async(dispatch_get_main_queue(), ^{
            [UIPasteboard generalPasteboard].string = text;
            completion(YES, @"已写入剪贴板（当前系统未暴露 XCPointerEventPath.typeText）");
        });
    } @catch (NSException *exception) {
        completion(NO, exception.reason ?: @"typeText 异常");
    }
}

- (void)pressHomeWithCompletion:(void (^)(BOOL success, NSString * _Nullable error))completion {
    @try {
        Class deviceCls = NSClassFromString(@"XCUIDevice");
        if (deviceCls) {
            SEL sharedSel = NSSelectorFromString(@"sharedDevice");
            SEL pressSel = NSSelectorFromString(@"pressButton:");
            if ([deviceCls respondsToSelector:sharedSel]) {
                id dev = ((id (*)(id, SEL))objc_msgSend)(deviceCls, sharedSel);
                if ([dev respondsToSelector:pressSel]) {
                    ((void (*)(id, SEL, NSInteger))objc_msgSend)(dev, pressSel, 1);
                    completion(YES, nil);
                    return;
                }
            }
        }
        completion(NO, @"XCUIDevice pressButton 不可用");
    } @catch (NSException *exception) {
        completion(NO, exception.reason ?: @"home 异常");
    }
}

#pragma mark - Multi-Path Screenshot (XCUIScreen -> DaemonSession -> AXClient)

- (nullable NSData *)captureScreenPNGData:(NSError * _Nullable * _Nullable)error {
    [self resolveAutomationClients];

    // 路径 1: XCUIScreen.mainScreen.screenshot.PNGRepresentation
    @try {
        Class screenCls = NSClassFromString(@"XCUIScreen");
        if (screenCls) {
            SEL mainSel = NSSelectorFromString(@"mainScreen");
            SEL shotSel = NSSelectorFromString(@"screenshot");
            SEL pngSel = NSSelectorFromString(@"PNGRepresentation");
            if ([screenCls respondsToSelector:mainSel]) {
                id mainScreen = ((id (*)(id, SEL))objc_msgSend)(screenCls, mainSel);
                if ([mainScreen respondsToSelector:shotSel]) {
                    id shot = ((id (*)(id, SEL))objc_msgSend)(mainScreen, shotSel);
                    if ([shot respondsToSelector:pngSel]) {
                        NSData *data = ((NSData * (*)(id, SEL))objc_msgSend)(shot, pngSel);
                        if (data.length > 0) return data;
                    }
                }
            }
        }
    } @catch (NSException *ignored) {
        (void)ignored;
    }

    // 路径 2: XCTRunnerDaemonSession requestScreenshotWithReply: (同步等待 3 秒)
    if (self.daemonSession) {
        @try {
            SEL reqShotSel = NSSelectorFromString(@"requestScreenshotWithReply:");
            if ([self.daemonSession respondsToSelector:reqShotSel]) {
                dispatch_semaphore_t sem = dispatch_semaphore_create(0);
                __block NSData *captured = nil;
                void (^replyBlock)(id, NSError *) = ^(id imgObj, NSError *err) {
                    (void)err;
                    if ([imgObj isKindOfClass:[NSData class]]) {
                        captured = (NSData *)imgObj;
                    } else if (imgObj) {
                        SEL dataSel = NSSelectorFromString(@"data");
                        SEL pngSel = NSSelectorFromString(@"PNGRepresentation");
                        if ([imgObj respondsToSelector:dataSel]) {
                            captured = ((NSData * (*)(id, SEL))objc_msgSend)(imgObj, dataSel);
                        } else if ([imgObj respondsToSelector:pngSel]) {
                            captured = ((NSData * (*)(id, SEL))objc_msgSend)(imgObj, pngSel);
                        }
                    }
                    dispatch_semaphore_signal(sem);
                };
                ((void (*)(id, SEL, id))objc_msgSend)(self.daemonSession, reqShotSel, replyBlock);
                dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)));
                if (captured.length > 0) return captured;
            }
        } @catch (NSException *ignored) {
            (void)ignored;
        }
    }

    if (error) {
        *error = [NSError errorWithDomain:@"IOSAgentHost"
                                     code:503
                                 userInfo:@{NSLocalizedDescriptionKey: @"截屏失败：XCUIScreen 与 DaemonSession 均未返回图像数据，请确认已激活 Automation Running"}];
    }
    return nil;
}

#pragma mark - Multi-Path Accessibility Tree (AXClient -> DaemonSession -> XCUIApplication)

- (NSString *)elementTypeNameForCode:(NSInteger)code {
    switch (code) {
        case 1: return @"XCUIElementTypeOther";
        case 2: return @"XCUIElementTypeApplication";
        case 3: return @"XCUIElementTypeGroup";
        case 4: return @"XCUIElementTypeWindow";
        case 7: return @"XCUIElementTypeAlert";
        case 9: return @"XCUIElementTypeButton";
        case 20: return @"XCUIElementTypeNavigationBar";
        case 21: return @"XCUIElementTypeTabBar";
        case 23: return @"XCUIElementTypeToolbar";
        case 25: return @"XCUIElementTypeTable";
        case 32: return @"XCUIElementTypeCollectionView";
        case 40: return @"XCUIElementTypeSwitch";
        case 42: return @"XCUIElementTypeLink";
        case 43: return @"XCUIElementTypeImage";
        case 44: return @"XCUIElementTypeIcon";
        case 45: return @"XCUIElementTypeSearchField";
        case 46: return @"XCUIElementTypeScrollView";
        case 48: return @"XCUIElementTypeStaticText";
        case 49: return @"XCUIElementTypeTextField";
        case 50: return @"XCUIElementTypeSecureTextField";
        case 52: return @"XCUIElementTypeTextView";
        case 62: return @"XCUIElementTypeCell";
        case 75: return @"XCUIElementTypeWebView";
        default: return [NSString stringWithFormat:@"XCUIElementType(%ld)", (long)code];
    }
}

- (void)collectSnapshotsFromNode:(id)snapshot
                     parentIndex:(NSInteger)parentIndex
                           query:(NSDictionary<NSString *, id> *)query
                         results:(NSMutableArray<NSDictionary<NSString *, id> *> *)results {
    if (!snapshot) return;

    NSString *label = @"";
    NSString *identifier = @"";
    NSString *valueStr = @"";
    NSString *typeStr = @"";
    BOOL isSelected = NO;
    BOOL isEnabled = YES;
    CGRect frame = CGRectZero;

    @try {
        id vLabel = [snapshot valueForKey:@"label"];
        if ([vLabel isKindOfClass:[NSString class]]) label = vLabel;

        id vIdent = [snapshot valueForKey:@"identifier"];
        if ([vIdent isKindOfClass:[NSString class]]) identifier = vIdent;

        id vVal = [snapshot valueForKey:@"value"];
        if (vVal && vVal != [NSNull null]) valueStr = [NSString stringWithFormat:@"%@", vVal];

        id vType = [snapshot valueForKey:@"elementType"];
        if ([vType isKindOfClass:[NSNumber class]]) {
            typeStr = [self elementTypeNameForCode:[vType integerValue]];
        } else if (vType) {
            typeStr = [NSString stringWithFormat:@"%@", vType];
        }

        id vSel = [snapshot valueForKey:@"selected"];
        if ([vSel respondsToSelector:@selector(boolValue)]) isSelected = [vSel boolValue];

        id vEn = [snapshot valueForKey:@"enabled"];
        if ([vEn respondsToSelector:@selector(boolValue)]) isEnabled = [vEn boolValue];

        id vFrame = [snapshot valueForKey:@"frame"];
        if ([vFrame isKindOfClass:[NSValue class]]) {
            frame = [vFrame CGRectValue];
        }
    } @catch (NSException *ignored) {
        (void)ignored;
    }

    BOOL visible = (frame.size.width > 0 && frame.size.height > 0);
    BOOL matched = YES;
    NSString *qLabel = query[@"label"];
    NSString *qLabelContains = query[@"label_contains"];
    NSString *qValue = query[@"value"];
    NSString *qValueContains = query[@"value_contains"];
    NSString *qName = query[@"name"];
    NSString *qType = query[@"type"];

    if (qLabel.length > 0 && ![label isEqualToString:qLabel]) matched = NO;
    if (qLabelContains.length > 0 && [label rangeOfString:qLabelContains].location == NSNotFound) matched = NO;
    if (qValue.length > 0 && ![valueStr isEqualToString:qValue]) matched = NO;
    if (qValueContains.length > 0 && [valueStr rangeOfString:qValueContains].location == NSNotFound) matched = NO;
    if (qName.length > 0 && ![identifier isEqualToString:qName]) matched = NO;
    if (qType.length > 0 && ![typeStr isEqualToString:qType]) matched = NO;
    if (query[@"visible"] != nil && [query[@"visible"] boolValue] && !visible) matched = NO;
    if (query[@"selected"] != nil && [query[@"selected"] boolValue] != isSelected) matched = NO;
    if (query[@"enabled"] != nil && [query[@"enabled"] boolValue] != isEnabled) matched = NO;

    NSInteger currentIndex = (NSInteger)results.count;
    BOOL returnFullTree = [query[@"full_tree"] boolValue];
    if (matched || returnFullTree) {
        [results addObject:@{
            @"index": @(currentIndex),
            @"parent_index": @(parentIndex),
            @"matched": @(matched),
            @"label": label,
            @"name": identifier,
            @"value": valueStr,
            @"type": typeStr,
            @"visible": @(visible),
            @"selected": @(isSelected),
            @"enabled": @(isEnabled),
            @"frame": @{
                @"x": @(frame.origin.x),
                @"y": @(frame.origin.y),
                @"width": @(frame.size.width),
                @"height": @(frame.size.height)
            },
            @"center": @{
                @"x": @(CGRectGetMidX(frame)),
                @"y": @(CGRectGetMidY(frame))
            }
        }];
    }

    @try {
        id children = [snapshot valueForKey:@"children"];
        if ([children isKindOfClass:[NSArray class]]) {
            NSInteger nextParent = (matched || returnFullTree) ? currentIndex : parentIndex;
            for (id child in (NSArray *)children) {
                [self collectSnapshotsFromNode:child parentIndex:nextParent query:query results:results];
            }
        }
    } @catch (NSException *ignored) {
        (void)ignored;
    }
}

- (NSArray *)fetchActiveApplicationElements {
    // 1. axClient.activeApplications
    if (self.axClient) {
        SEL activeSel = NSSelectorFromString(@"activeApplications");
        if ([self.axClient respondsToSelector:activeSel]) {
            @try {
                NSArray *apps = ((NSArray * (*)(id, SEL))objc_msgSend)(self.axClient, activeSel);
                if (apps.count > 0) return apps;
            } @catch (NSException *ignored) {
                (void)ignored;
            }
        }
    }

    // 2. daemonSession.requestActiveApplicationsWithReply:
    if (self.daemonSession) {
        SEL reqAppsSel = NSSelectorFromString(@"requestActiveApplicationsWithReply:");
        if ([self.daemonSession respondsToSelector:reqAppsSel]) {
            dispatch_semaphore_t sem = dispatch_semaphore_create(0);
            __block NSArray *apps = nil;
            void (^reply)(NSArray *, NSError *) = ^(NSArray *arr, NSError *err) {
                (void)err;
                apps = arr;
                dispatch_semaphore_signal(sem);
            };
            @try {
                ((void (*)(id, SEL, id))objc_msgSend)(self.daemonSession, reqAppsSel, reply);
                dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)));
            } @catch (NSException *ignored) {
                (void)ignored;
            }
            if (apps.count > 0) return apps;
        }
    }
    return @[];
}

- (nullable id)fetchSnapshotForElement:(id)elem {
    // 1. axClient snapshotForElement:attributes:parameters:error:
    if (self.axClient) {
        SEL snapSel = NSSelectorFromString(@"snapshotForElement:attributes:parameters:error:");
        if ([self.axClient respondsToSelector:snapSel]) {
            @try {
                NSError *err = nil;
                id snap = ((id (*)(id, SEL, id, id, id, NSError **))objc_msgSend)(self.axClient, snapSel, elem, nil, nil, &err);
                if (snap) return snap;
            } @catch (NSException *ignored) {
                (void)ignored;
            }
        }
    }

    // 2. daemonSession requestSnapshotForElement:attributes:parameters:reply:
    if (self.daemonSession) {
        SEL reqSnapSel = NSSelectorFromString(@"requestSnapshotForElement:attributes:parameters:reply:");
        if ([self.daemonSession respondsToSelector:reqSnapSel]) {
            dispatch_semaphore_t sem = dispatch_semaphore_create(0);
            __block id snap = nil;
            void (^reply)(id, NSError *) = ^(id s, NSError *err) {
                (void)err;
                snap = s;
                dispatch_semaphore_signal(sem);
            };
            @try {
                ((void (*)(id, SEL, id, id, id, id))objc_msgSend)(self.daemonSession, reqSnapSel, elem, nil, nil, reply);
                dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3.0 * NSEC_PER_SEC)));
            } @catch (NSException *ignored) {
                (void)ignored;
            }
            if (snap) return snap;
        }
    }
    return nil;
}

- (nullable NSArray<NSDictionary<NSString *, id> *> *)findNodesWithQuery:(NSDictionary<NSString *, id> *)query
                                                                   error:(NSError * _Nullable * _Nullable)error {
    [self resolveAutomationClients];
    NSMutableArray<NSDictionary<NSString *, id> *> *results = [NSMutableArray array];

    if (!self.axClient && !self.daemonSession) {
        if (error) {
            *error = [NSError errorWithDomain:@"IOSAgentHost"
                                         code:503
                                     userInfo:@{NSLocalizedDescriptionKey: @"未获取到 AXClient 或 DaemonSession，请先激活 Agent 模式"}];
        }
        return nil;
    }

    @try {
        NSArray *apps = [self fetchActiveApplicationElements];
        for (id appElem in apps) {
            id snapshot = [self fetchSnapshotForElement:appElem];
            if (snapshot) {
                [self collectSnapshotsFromNode:snapshot parentIndex:-1 query:query results:results];
            }
        }

        // 兜底：若 activeApplications 为空，尝试直接通过 XCUIApplication(SpringBoard) 拿快照
        if (results.count == 0) {
            Class appCls = NSClassFromString(@"XCUIApplication");
            if (appCls) {
                SEL initPrivSel = NSSelectorFromString(@"initPrivateWithPath:bundleID:");
                id appObj = [appCls alloc];
                if ([appObj respondsToSelector:initPrivSel]) {
                    appObj = ((id (*)(id, SEL, id, NSString *))objc_msgSend)(appObj, initPrivSel, nil, @"com.apple.springboard");
                    SEL snapSel = NSSelectorFromString(@"snapshotWithError:");
                    if ([appObj respondsToSelector:snapSel]) {
                        NSError *snapErr = nil;
                        id snap = ((id (*)(id, SEL, NSError **))objc_msgSend)(appObj, snapSel, &snapErr);
                        if (snap) {
                            [self collectSnapshotsFromNode:snap parentIndex:-1 query:query results:results];
                        }
                    }
                }
            }
        }

        return results;
    } @catch (NSException *exception) {
        if (error) {
            *error = [NSError errorWithDomain:@"IOSAgentHost"
                                         code:500
                                     userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"findNodes 异常"}];
        }
        return nil;
    }
}

- (nullable NSDictionary<NSString *, id> *)hitTestAtPoint:(CGPoint)point
                                                    error:(NSError * _Nullable * _Nullable)error {
    NSArray<NSDictionary<NSString *, id> *> *allNodes = [self findNodesWithQuery:@{@"visible": @YES} error:error];
    if (!allNodes) return nil;

    NSDictionary<NSString *, id> *best = nil;
    CGFloat bestArea = CGFLOAT_MAX;

    for (NSDictionary<NSString *, id> *node in allNodes) {
        NSDictionary *f = node[@"frame"];
        if (![f isKindOfClass:[NSDictionary class]]) continue;
        CGRect rect = CGRectMake(
            [f[@"x"] doubleValue],
            [f[@"y"] doubleValue],
            [f[@"width"] doubleValue],
            [f[@"height"] doubleValue]
        );
        if (CGRectContainsPoint(rect, point)) {
            CGFloat area = rect.size.width * rect.size.height;
            if (area > 0 && area <= bestArea) {
                bestArea = area;
                best = node;
            }
        }
    }
    return best ?: @{};
}

@end
