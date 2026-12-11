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
    // iOS 17+ Personalized DDI 挂载在 /System/Developer，iOS 15-16 挂载在 /Developer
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
        self.lastErrorMessage = @"未检测到 DeveloperDiskImage，请先在 Windows 运行 activate.py 挂载 DDI";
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
        @"XCUIDevice"
    ];
    NSMutableDictionary<NSString *, NSNumber *> *result = [NSMutableDictionary dictionary];
    for (NSString *name in classNames) {
        result[name] = @(NSClassFromString(name) != Nil);
    }
    return result;
}

- (NSDictionary<NSString *, id> *)probeStatus {
    [self detectDDIRoot];
    UIScreen *screen = [UIScreen mainScreen];
    return @{
        @"ddi_mounted": @(self.ddiMounted),
        @"ddi_root": self.detectedDDIRoot ?: [NSNull null],
        @"automation_active": @(self.automationActive),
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
            // 1. 获取或初始化 XCTRunnerDaemonSession
            Class sessionCls = NSClassFromString(@"XCTRunnerDaemonSession");
            id session = nil;
            if (sessionCls) {
                SEL sharedSel = NSSelectorFromString(@"sharedSession");
                if ([sessionCls respondsToSelector:sharedSel]) {
                    session = ((id (*)(id, SEL))objc_msgSend)(sessionCls, sharedSel);
                }
            }
            self.daemonSession = session;

            // 2. 获取或初始化 XCAXClient_iOS（无障碍查询与事件通道）
            Class axCls = NSClassFromString(@"XCAXClient_iOS");
            if (axCls) {
                SEL sharedAxSel = NSSelectorFromString(@"sharedClient");
                if ([axCls respondsToSelector:sharedAxSel]) {
                    self.axClient = ((id (*)(id, SEL))objc_msgSend)(axCls, sharedAxSel);
                }
            }

            if (!session) {
                self.lastErrorMessage = @"已加载 DDI 框架，但未找到 XCTRunnerDaemonSession 类";
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(NO, self.lastErrorMessage);
                });
                return;
            }

            // 3. 触发系统级 Automation Mode（弹出 XCTest 锁屏密码验证 -> Automation Running）
            SEL enableAsyncSel = NSSelectorFromString(@"enableAutomationModeWithReply:");
            SEL enableSyncSel = NSSelectorFromString(@"enableAutomationModeWithError:");

            if ([session respondsToSelector:enableAsyncSel]) {
                void (^replyBlock)(BOOL, NSError *) = ^(BOOL enabled, NSError * _Nullable err) {
                    self.automationActive = enabled;
                    self.lastErrorMessage = enabled ? nil : (err.localizedDescription ?: @"Automation Mode 授权被拒绝或超时");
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
                self.lastErrorMessage = enabled ? nil : (err.localizedDescription ?: @"enableAutomationModeWithError 返回 NO");
                dispatch_async(dispatch_get_main_queue(), ^{
                    completion(enabled, enabled ? @"Automation Running 已激活，可拔掉 USB 线" : self.lastErrorMessage);
                });
                return;
            }

            // 若当前 iOS 版本 selector 名称变化，返回已探测的可用方法便于定位
            self.automationActive = (self.axClient != nil);
            self.lastErrorMessage = @"已建立 DDI 会话，但未匹配到标准 enableAutomationMode selector";
            dispatch_async(dispatch_get_main_queue(), ^{
                completion(self.automationActive, self.lastErrorMessage);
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

#pragma mark - Touch & Gesture Synthesis

- (void)dispatchEventRecord:(id)eventRecord completion:(void (^)(BOOL success, NSString * _Nullable error))completion {
    if (!eventRecord) {
        completion(NO, @"构造 XCSynthesizedEventRecord 失败");
        return;
    }

    id target = self.daemonSession ?: self.axClient;
    if (!target) {
        completion(NO, @"Agent 未激活，请先调用 /activate");
        return;
    }

    SEL synthSel = NSSelectorFromString(@"synthesizeEvent:completion:");
    if ([target respondsToSelector:synthSel]) {
        void (^doneBlock)(NSError * _Nullable) = ^(NSError * _Nullable err) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (err) {
                    completion(NO, err.localizedDescription);
                } else {
                    completion(YES, nil);
                }
            });
        };
        ((void (*)(id, SEL, id, id))objc_msgSend)(target, synthSel, eventRecord, doneBlock);
        return;
    }

    completion(NO, @"当前会话对象不支持 synthesizeEvent:completion:");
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
        // 多段缓动插值，模拟真人加减速滑动曲线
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

- (void)pressHomeWithCompletion:(void (^)(BOOL success, NSString * _Nullable error))completion {
    @try {
        Class deviceCls = NSClassFromString(@"XCUIDevice");
        if (deviceCls) {
            SEL sharedSel = NSSelectorFromString(@"sharedDevice");
            SEL pressSel = NSSelectorFromString(@"pressButton:");
            if ([deviceCls respondsToSelector:sharedSel]) {
                id dev = ((id (*)(id, SEL))objc_msgSend)(deviceCls, sharedSel);
                if ([dev respondsToSelector:pressSel]) {
                    // XCUIDeviceButtonHome = 1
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

#pragma mark - Screenshot & Accessibility Query

- (nullable NSData *)captureScreenPNGData:(NSError * _Nullable * _Nullable)error {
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
                        if (data.length > 0) {
                            return data;
                        }
                    }
                }
            }
        }
        if (error) {
            *error = [NSError errorWithDomain:@"IOSAgentHost"
                                         code:503
                                     userInfo:@{NSLocalizedDescriptionKey: @"截屏不可用：请确认已激活 Automation Running"}];
        }
        return nil;
    } @catch (NSException *exception) {
        if (error) {
            *error = [NSError errorWithDomain:@"IOSAgentHost"
                                         code:500
                                     userInfo:@{NSLocalizedDescriptionKey: exception.reason ?: @"screenshot 异常"}];
        }
        return nil;
    }
}

- (void)collectSnapshotsFromNode:(id)snapshot
                           query:(NSDictionary<NSString *, id> *)query
                         results:(NSMutableArray<NSDictionary<NSString *, id> *> *)results {
    if (!snapshot) return;

    NSString *label = @"";
    NSString *identifier = @"";
    NSString *valueStr = @"";
    NSString *typeStr = @"";
    CGRect frame = CGRectZero;

    @try {
        id vLabel = [snapshot valueForKey:@"label"];
        if ([vLabel isKindOfClass:[NSString class]]) label = vLabel;

        id vIdent = [snapshot valueForKey:@"identifier"];
        if ([vIdent isKindOfClass:[NSString class]]) identifier = vIdent;

        id vVal = [snapshot valueForKey:@"value"];
        if (vVal && vVal != [NSNull null]) valueStr = [NSString stringWithFormat:@"%@", vVal];

        id vType = [snapshot valueForKey:@"elementType"];
        if (vType) typeStr = [NSString stringWithFormat:@"%@", vType];

        id vFrame = [snapshot valueForKey:@"frame"];
        if ([vFrame isKindOfClass:[NSValue class]]) {
            frame = [vFrame CGRectValue];
        }
    } @catch (NSException *ignored) {
        (void)ignored;
    }

    BOOL matched = YES;
    NSString *qLabel = query[@"label"];
    NSString *qLabelContains = query[@"label_contains"];
    NSString *qName = query[@"name"];
    NSString *qType = query[@"type"];

    if (qLabel.length > 0 && ![label isEqualToString:qLabel]) matched = NO;
    if (qLabelContains.length > 0 && [label rangeOfString:qLabelContains].location == NSNotFound) matched = NO;
    if (qName.length > 0 && ![identifier isEqualToString:qName]) matched = NO;
    if (qType.length > 0 && ![typeStr isEqualToString:qType]) matched = NO;

    BOOL visible = (frame.size.width > 0 && frame.size.height > 0);
    if (query[@"visible"] != nil && [query[@"visible"] boolValue] && !visible) matched = NO;

    if (matched) {
        [results addObject:@{
            @"label": label,
            @"name": identifier,
            @"value": valueStr,
            @"type": typeStr,
            @"visible": @(visible),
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
            for (id child in (NSArray *)children) {
                [self collectSnapshotsFromNode:child query:query results:results];
            }
        }
    } @catch (NSException *ignored) {
        (void)ignored;
    }
}

- (nullable NSArray<NSDictionary<NSString *, id> *> *)findNodesWithQuery:(NSDictionary<NSString *, id> *)query
                                                                   error:(NSError * _Nullable * _Nullable)error {
    NSMutableArray<NSDictionary<NSString *, id> *> *results = [NSMutableArray array];
    if (!self.axClient) {
        if (error) {
            *error = [NSError errorWithDomain:@"IOSAgentHost"
                                         code:503
                                     userInfo:@{NSLocalizedDescriptionKey: @"AX 客户端未就绪，请先激活 Agent 模式"}];
        }
        return nil;
    }

    @try {
        SEL activeAppsSel = NSSelectorFromString(@"activeApplications");
        SEL snapshotSel = NSSelectorFromString(@"snapshotForElement:attributes:parameters:error:");
        if (![self.axClient respondsToSelector:activeAppsSel]) {
            if (error) {
                *error = [NSError errorWithDomain:@"IOSAgentHost"
                                             code:501
                                         userInfo:@{NSLocalizedDescriptionKey: @"XCAXClient_iOS 不支持 activeApplications"}];
            }
            return nil;
        }
        NSArray *apps = ((NSArray * (*)(id, SEL))objc_msgSend)(self.axClient, activeAppsSel);
        for (id appElem in apps) {
            if ([self.axClient respondsToSelector:snapshotSel]) {
                NSError *snapErr = nil;
                id snapshot = ((id (*)(id, SEL, id, id, id, NSError **))objc_msgSend)(
                    self.axClient, snapshotSel, appElem, nil, nil, &snapErr
                );
                if (snapshot) {
                    [self collectSnapshotsFromNode:snapshot query:query results:results];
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
