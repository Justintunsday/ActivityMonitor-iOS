# Activity Monitor · 活动监视器

面向 iOS 16+ 的独立 UIKit / Objective-C 只读监视器。界面和采样实现独立编写，不含 macOS 程序、苹果图标或框架副本。非 Apple 官方移植版。

## 下载与安装

在本仓库 **Actions → Activity Monitor · iOS** 选择通过的构建，下载 ActivityMonitor-iOS16-arm64，解开外层 Actions ZIP。Build 3 提供三种文件：

| 已有安装环境 | 文件 |
| --- | --- |
| 已有兼容 TrollStore | 优先 ActivityMonitor-0.1.0-b3-iOS16-arm64.tipa |
| 需要 IPA 格式 | ActivityMonitor-0.1.0-b3-iOS16-arm64.ipa（与 TIPA 逐字节相同） |
| 已有兼容 Rootless 环境（如 Dopamine） | ActivityMonitor-0.1.0-b3-iOS16-arm64-rootless.deb |

Rootless 包使用架构 iphoneos-arm64、独立 ActivityMonitorRootless.app 和 bundle ID，安装路径 /var/jb/Applications/ActivityMonitorRootless.app，显示名称“活动监视器 JB”；不会替换另一个 IPA/TIPA 安装。打包不带安装脚本、后台服务、注入、额外权限声明或工具。若装包后桌面尚未出现，可使用已有包管理环境的刷新桌面能力。需要在兼容设备上实际测试安装。

两种 App 均为 ad hoc 签名、无额外特权的设备包，不是 App Store 或企业分发包。安装方式不意味着一定能读取所有进程。三个包的 SHA-256 分别记录在 SHA256SUMS，在解压后的目录运行 shasum -a 256 -c SHA256SUMS 可复核。

## 实时进程

- 等待两次采样，点列名排序，放大镜按短名称或 PID 搜索；点进程查看明确的资源状态。CPU 页可展开各核心负载，复用整机采样，核心按系统返回顺序编号。
- 打开右上角 **⋯ → 实时访问诊断**，分别查看 BSD sysctl 和 libproc 的返回情况（成功、空列表、不可用、拒绝、其他失败或容量限制），以及可读名称、资源计数、权限拒绝和进程退出/不可见数量。
- 在平台提供的已有权限内，读取 sysctl 的 KERN_PROC_ALL 和 [XNU libproc 的 proc_listpids / proc_name](https://github.com/apple-oss-distributions/xnu/blob/main/libsyscall/wrappers/libproc/libproc.h)，两源的可见 PID 去重合并（不包含 PID 0），最多 8192 项；可能保留只可读 PID 的条目，短名无法取得时明确显示。列表估算、满缓冲和瞬时失败进行有限重试；拒绝后不反复请求本接口，直到下一次刷新会话重新开始。没有尝试获取其他进程的任务端口、参数、路径或内存。
- 资源计数通过同一 libproc 实现的 [rusage_info_v2](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/sys/resource.h) 可选读取。没有符号或访问被拒时，本应用使用 getrusage 和 task_info 兜底，其他进程不伪造数据。进程列表和资源读取权限相互独立。详情通过进程启动身份防止把复用 PID 当成原进程。
- **系统是否向普通应用提供全部实时 PID 与指标，必须在真机上验证。** 既有 Rootless 环境和 TrollStore 都不是全部可见的保证；即使两种查询成功，也只显示系统实际返回的范围。模拟器不列出 Mac 宿主进程。

## 只读离线快照（JetsamEvent）

如果系统限制实时进程列表，可浏览设备已经生成的分析数据：

1. 打开 iPhone 设置 → 隐私与安全性 → 分析与改进 → 分析数据，选择已有 JetsamEvent-… .ips。
2. 用系统分享功能保存到“文件”。在监视器的 ⋯ 菜单或列表底部点“导入离线快照”，主动选择该报告。
3. 独立页面明确标示“非实时”，显示报告记录时间，按报告 rpages 降序浏览名称、PID（缺失时标明）和记录内存，支持搜索。仅在报告提供合理 pageSize 时换算字节，否则显示页数；不会推断 CPU 使用率。参考 [Apple 对 Jetsam 报告的字段说明](https://developer.apple.com/documentation/xcode/identifying-high-memory-use-with-jetsam-event-reports)。

它不是当前进程列表：分析报告只代表发生事件时记录的进程；没有报告时不会生成或伪造快照。只打开用户选定的文件，大小上限 8 MB、最多 8192 条记录。不会遍历分析数据目录、上传内容、写入报告副本或保留原始报告。浏览离线记录时暂停实时采样。

## 实时数据口径与续航

| 页面 | 上方趋势图 | 下方可读进程列 |
| --- | --- | --- |
| CPU | 所有核心的用户（含 nice）、系统时间差，合计 100% | 单核 100%，进程可超过 100%；物理内存 |
| 内存 | 本应用物理内存，附物理总量和空闲页 | CPU、物理内存 |
| 能耗 | 电池电量和温度状态 | CPU、中断唤醒次数/秒，不是能耗评分 |
| 磁盘 | 本应用物理磁盘读写速率 | 可读进程的读写速率 |
| 网络 | 可见 en / pdp_ip 接口的速率，不含隧道 | CPU、内存；不把整机流量归因给进程 |

次序变化、PID 复用、计数回退和接口变化不混合计算。速率使用实际单调间隔，首帧缺失时显示 —。左上角暂停、右上角切换 1 / 2 / 5 / 10 秒间隔。低电量最短 5 秒，过热最短 10 秒，离开前台停采。历史最多 60 次，只在内存中；不联网传输采样数据、不控制进程。

## 构建与验证

需 macOS、完整 Xcode、Python 3。不需要第三方运行库、个人开发者证书或 Xcode 工程。

    bash scripts/test.sh                 # Linux / macOS C11：计数、读取重试、PID 去重
    bash scripts/test-apple.sh           # macOS：自建两个短命子进程和 Jetsam 读取逻辑
    bash scripts/build.sh device         # dist/：tipa、ipa、rootless.deb、SHA256SUMS
    bash scripts/simulator.sh            # 实际启动 UIKit 场景及测试

macOS 主机测试观察自己新建的临时子进程，不打印其他宿主进程列表；它不是 iPhone 权限测试。模拟器使用实际 UIKit 场景、真实可读取的本应用采样和合成的离线报告，截图包含实时及离线页面。设备构建校验 ARM64、最低版本 iOS 16、ad hoc 签名命令、无额外 entitlement blobs、图标、两类签名分别校验和测试入口排除；Rootless 包同时限制安装范围与控制区内容。

建议在 iPhone SE 2 / iOS 16.1.1 实测 Rootless 和 TrollStore 两个独立 App 启动、进程来源状态及数值覆盖，再检查切换网络、前后台、低电量和真实功耗。模拟器及 Mac 测试不能替代真机验证。
