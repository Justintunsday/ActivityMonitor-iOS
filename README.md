# Activity Monitor · 活动监视器

面向 iOS 16 及以上的独立 UIKit / Objective-C 只读监视器。界面和采样实现均独立编写，不包含 macOS 程序、苹果图标或私有框架副本。此项目不是 Apple 官方移植版。

## 安装与使用

1. 在本仓库 **Actions → Activity Monitor · iOS** 选择一次通过的构建，下载 `ActivityMonitor-iOS16-arm64`。解开外层 Actions ZIP，保留 `.ipa` 本身，不再解包。
2. 在已有兼容 TrollStore 的自有设备上用它打开 `ActivityMonitor-0.1.0-b2-iOS16-arm64.ipa`。这是 **ad hoc 签名、无额外特权的设备包**，不是 App Store 或企业分发包。项目不安装 TrollStore，也不改变系统权限。最低部署版本不代表每个系统都有兼容的安装器。
3. 等两次采样后查看速率。CPU 页可展开“各核心负载”，与整机图共用同一份采样，不需要额外访问。核心按系统返回的顺序编号，不推测性能核或能效核。
4. 点列名排序，点放大镜按名称或 PID 筛选，点进程看详情。左上角暂停，右上角调整 1 / 2 / 5 / 10 秒间隔。

## 数据口径

| 页面 | 上方趋势图 | 下方进程列 |
| --- | --- | --- |
| CPU | 所有核心的用户（含 nice）、系统时间差，合计 100% | 单核 100%，进程可超过 100%；物理内存 |
| 内存 | 本应用物理内存占用，附物理总量和空闲页 | CPU、物理内存 |
| 能耗 | 设备电池电量，附温度状态 | CPU、中断唤醒次数/秒；不是能耗评分 |
| 磁盘 | 本应用物理磁盘读写速率 | 各可读进程的读写速率 |
| 网络 | 可见 en 和 pdp_ip 接口收发速率，不含隧道 | CPU、内存；不将整机流量归因到单个进程 |

- 整机处理器计数使用 `host_processor_info`。只有系统允许时才经 `sysctl` 读取可见的 PID 和短名称，最多 2,048 项。程序仅使用系统已经允许的读取能力，不要求额外授权，不尝试获取其他进程的任务端口。
- 进程资源依照 [Apple XNU 的 libproc 声明](https://github.com/apple-oss-distributions/xnu/blob/main/libsyscall/wrappers/libproc/libproc.h) 和 [rusage_info_v2](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/sys/resource.h) 进行可选读取；符号缺失或被拒时，只为本应用使用 getrusage 与 task_info 兜底。没有依赖 libsysmon 或 NetworkStatistics。
- **TrollStore 本身不保证能列出其他进程。** iOS 可能只允许读本应用，或只提供名称而不提供指标。缺失、刚刚启动、计数回退、接口改变和 PID 复用时不伪造数据。模拟器不枚举 Mac 宿主进程；整机指标可能来自宿主。
- 采样以单调时钟测量实际间隔，最多保留 60 个趋势点，切后台停止，低电量最短 5 秒，温度过高最短 10 秒。没有联网请求、日志上传、进程控制、注入、常驻服务或持久化进程列表。

## 自行构建

需 macOS、完整 Xcode 和 iOS SDK。无第三方运行库，不需要创建 Xcode 工程或填写个人开发者证书。运行：

```sh
bash scripts/test.sh                 # 也支持带 C11 编译器的 Linux
bash scripts/build.sh device         # dist/ 下的 ipa 和 SHA256SUMS
bash scripts/simulator.sh            # 另需可用的 iPhone 模拟器运行时
```

模拟器流程通过实际 UIKit 场景启动，读取两次实时样本，检查逐核数据与折叠状态、375 点宽度布局、五页切换、进程筛选、排序、详情、暂停、恢复和节能策略；排序测试临时使用三条内存样本，仅编译进模拟器。截图在恢复真实数据后生成。设备包另做架构、最低系统版本、签名命令、图标及测试入口排除检查。

### 真机验收

建议先在 iPhone SE 2 / iOS 16.1.1 验证桌面图标、冷启动和小屏布局，再记录进程可见范围、离开前台后首帧是否丢弃旧速率、网络切换与低电量间隔。模拟器结果不能代替真实设备安装、系统访问范围、耗电、网络吞吐或热状态测试。
