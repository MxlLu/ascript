#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface AutomationEngine : NSObject

+ (instancetype)sharedEngine NS_SWIFT_NAME(shared());

/// 当前是否已检测到 DeveloperDiskImage 挂载
@property (nonatomic, assign, readonly) BOOL ddiMounted;

/// 当前是否处于 Automation Running 活跃状态
@property (nonatomic, assign, readonly) BOOL automationActive;

/// 最近一次诊断/错误信息
@property (nonatomic, copy, readonly, nullable) NSString *lastErrorMessage;

/// 探测 DDI 挂载路径、动态加载框架与 ObjC 运行时类解析状态
- (NSDictionary<NSString *, id> *)probeStatus;

/// 加载 DDI 内系统测试框架并请求开启 Automation Mode（弹出 XCTest 锁屏密码授权）
- (void)activateAutomationModeWithCompletion:(void (^)(BOOL success, NSString *message))completion;

/// 合成单点触控（逻辑坐标 pt）
- (void)tapAtPoint:(CGPoint)point completion:(void (^)(BOOL success, NSString * _Nullable error))completion;

/// 合成长按触控（逻辑坐标 pt，duration 单位秒）
- (void)longPressAtPoint:(CGPoint)point
                duration:(NSTimeInterval)duration
              completion:(void (^)(BOOL success, NSString * _Nullable error))completion;

/// 合成拟人化滑动手势（逻辑坐标 pt，duration 单位秒）
- (void)swipeFromPoint:(CGPoint)start
               toPoint:(CGPoint)end
              duration:(NSTimeInterval)duration
            completion:(void (^)(BOOL success, NSString * _Nullable error))completion;

/// 按下 Home 键
- (void)pressHomeWithCompletion:(void (^)(BOOL success, NSString * _Nullable error))completion;

/// 截屏并返回 PNG 数据（需处于 Automation Running 状态）
- (nullable NSData *)captureScreenPNGData:(NSError * _Nullable * _Nullable)error;

/// 按条件检索当前前台应用的可访问性控件节点
- (nullable NSArray<NSDictionary<NSString *, id> *> *)findNodesWithQuery:(NSDictionary<NSString *, id> *)query
                                                                   error:(NSError * _Nullable * _Nullable)error;

/// 点探测：按逻辑坐标 (pt) 反查该位置最内层可见控件
- (nullable NSDictionary<NSString *, id> *)hitTestAtPoint:(CGPoint)point
                                                    error:(NSError * _Nullable * _Nullable)error;

@end

NS_ASSUME_NONNULL_END
