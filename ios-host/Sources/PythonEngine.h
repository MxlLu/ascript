#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// 原生嵌入式 CPython 3.12 运行时（基于 BeeWare Python.xcframework）。
/// 支持在 iPhone 本机脱机运行 Python 3 与 ascript.ios 兼容脚本，支持实时日志流与随时中断。
@interface PythonEngine : NSObject

+ (instancetype)sharedEngine NS_SWIFT_NAME(shared());

@property (nonatomic, assign, readonly) BOOL isInitialized;
@property (nonatomic, assign, readonly) BOOL isRunning;
@property (nonatomic, copy, readonly) NSString *pythonVersion;

/// 初始化嵌入式 Python 解释器（幂等，仅初始化一次）
- (BOOL)ensureInitialized:(NSError * _Nullable * _Nullable)error;

/// 在后台线程运行指定工程的 Python 入口脚本
- (NSDictionary<NSString *, id> *)runProjectAtPath:(NSString *)projectDir
                                         entryFile:(NSString *)entryRelativePath
                                       projectName:(NSString *)projectName;

/// 直接运行一段 Python 代码（自动写入临时或指定路径执行）
- (NSDictionary<NSString *, id> *)runCode:(NSString *)code
                               projectDir:(NSString *)projectDir
                              displayName:(NSString *)displayName;

/// 请求停止当前正在运行的 Python 脚本
- (void)stop;

/// 获取当前运行状态与实时日志列表
- (NSDictionary<NSString *, id> *)statusSnapshot;

/// 清空日志
- (void)clearLogs;

/// 追加日志（可供 Swift 侧或 Python 桥接调用）
- (void)appendLog:(NSString *)line;

@end

NS_ASSUME_NONNULL_END
