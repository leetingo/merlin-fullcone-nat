# merlin-fullcone-nat

原生 Asuswrt-Merlin 的 FullCone NAT 插件。参考设备是 RT-BE88U（BCMHND 平台）。

本仓库的源码按 GPL-2.0 发布，见 `LICENSE`。仓库不含第三方二进制：内核模块
`xt_FULLCONENAT.ko`、两份 xtables 库和 `gostun`。构建前，你要自己准备这些
文件。来源和校验值见 `fullcone/PROVENANCE.md`。

## 契约

每个动词把路由器带到已保存设置描述的状态。中断后，再运行一次即可修复。
nat 表中 `FCN_POST`、`FCN_PRE`、`FCN_HAIRPIN` 三条链，以及带
`fullcone-owner` 注释的规则，属于本插件。插件不改动 nat 表中的其他对象。

## 目录结构

```
merlin-fullcone-nat/
├── fullcone/            插件本体（打包进 tar 的内容）
│   ├── fullcone.sh      入口：钩子、cru 与操作者都调用它，它执行同目录的 fullcone
│   ├── fullcone         运行时二进制（构建产物，不入库）
│   ├── install.sh       安装与升级（拷贝 → 钩子 → 挂载页面 → 应用设置）
│   ├── uninstall.sh     卸载（钩子 → 规则 → 设置 → 页面与菜单 → 目录）
│   ├── manifest.tsv     版本、内核、载荷 SHA-256
│   ├── web/fullcone.asp WebUI 页面
│   ├── payload/         内核模块与 xtables 扩展（不入库），目录名 <平台>-<内核版本>-<架构>
│   └── tools/gostun     STUN 自检用的二进制（不入库）
├── runtime/             运行时的 Go 源码
├── tests/test_core.sh   端到端测试：假路由器上跑真实发布包，约 40 秒
├── tests/test_release.sh  构建测试：字节可复现、测试门禁、载荷校验
├── tests/fixtures/      假路由器（固件命令的 PATH 替身）与测试用构建脚本
├── build-release.sh     构建入口（测试门禁 + 确定性打包）
└── dist/                构建产物（不入库）
```

## 兼容性

运行时按 `uname -r` 与 `uname -m` 找 `payload/*-<内核版本>-<架构>` 目录。
找不到时拒绝启用，并删除已有的插件规则。支持新内核，只需加一个载荷目录。
`manifest.tsv` 记录的目录是 `bcmhnd-4.19.294-aarch64`。

内核版本相同，不代表 ABI 完全一致。`insmod` 失败或规则创建失败时，插件
拒绝启用并删除已建的规则。当前载荷面向 BCMHND Merlin，xtables 扩展是
32 位 ARM。其他机型或固件必须实机验证。

## 构建与安装

构建机需要 Go 工具链与 python3（e2e 测试用）。先把四个第三方二进制放到
`fullcone/payload/bcmhnd-4.19.294-aarch64/` 与 `fullcone/tools/gostun`。
构建会按 `manifest.tsv` 校验它们的 SHA-256，不一致就停止。`go test` 与
`tests/test_core.sh` 不需要这些文件，`tests/test_release.sh` 需要。
`build-release.sh` 会先跑 `go test` 与 `tests/test_core.sh`。

```sh
./build-release.sh
# 输出 dist/merlin-fullcone-nat-<version>.tar.gz 与 SHA256SUMS

# 传到路由器 /tmp 后：
sha256sum -c SHA256SUMS
mkdir -p /tmp/fullcone-new && tar -xzf merlin-fullcone-nat-*.tar.gz -C /tmp/fullcone-new
sh /tmp/fullcone-new/install.sh
```

升级时直接运行新版的 `install.sh`，设置会保留。安装前请备份 `/jffs/addons/custom_settings.txt` 与
`/jffs/scripts/` 下的五个钩子。

## 移植到其他路由器

1. 只读查看目标：`uname -r`、`uname -m`、vermagic、`iptables -V`、
   xtables 库路径、模块签名策略。
2. 用 Chion82 的源码，针对目标内核构建 `xt_FULLCONENAT.ko`。再按路由器
   用户空间的 ABI 构建 xtables 扩展。
3. 放到 `fullcone/payload/<平台>-<uname -r>-<uname -m>/`，更新
   `manifest.tsv` 的平台、内核和哈希。运行时按目录名查找载荷。
4. 架构不同时，改 `build-release.sh` 里的 `GOARCH`。
5. 不要把现有载荷改名到新目录。内核架构、用户空间 ABI 与 iptables ABI
   是三个独立的兼容维度。
6. 在能恢复的设备上实机验证：启停、防火墙重建、重启、断电、WAN 切换。

## 关键设计（改动前必读）

- **开机由 rc 钩子启动规则**：`services-start` 与交换机、WAN、防火墙初始化
  并行运行（`rc/services.c`、`shared/scripts.c`）。所以 `boot` 动词只挂页面；
  规则由 `nat-start`、`firewall-start` 在 NAT 初始化之后建立。
- **异常关机后延迟 120 秒**：`services-stop` 写 `.clean-shutdown`。每次开机，
  第一个 rc 钩子或操作者动词检查并删除它。标记缺失且已启用时，规则等 120 秒再建立。内核
  模块若引起崩溃，用户可在这段时间从页面或 SSH 停用。操作者的 start 和
  stop 立即生效，不等待。
- **已收敛时不重建**：每次构建后，运行时保存插件规则的快照。rc 事件时
  快照不变，就不拆建规则，也不清 conntrack。快照不含其他规则：singbox 等
  插件每次 firewall 事件都把规则插到父链最前面。若为此重建，每次都会清空
  全部 UDP 会话。固件重写 nat 表时插件规则消失，快照改变，规则完整重建。
- **规则建立顺序**：内核拒绝在内建链跳不到的链里放 FULLCONENAT 规则。所以
  先建空链，再加父链跳转，最后加目标规则。
- **xt_comment**：固件不预载它。运行时在建规则前执行 `modprobe xt_comment`。
- **`fc` 不经 shell 调用**：`fc` 在部分 shell 里是内建命令。运行时直接执行
  PATH 上的 `fc`。
- **模块从不热卸载**：停用只删规则。
- **运行锁是 flock**：锁文件 `/var/lock/fullcone.flock`。持锁进程不论怎么
  退出，内核都释放锁。等锁超时的动词返回 75，不改设置和规则。
- **`custom_settings.txt` 会被整体覆盖**：固件 `write_custom_settings`
  （`httpd/data_arrays.c`）用页面提交的 `amng_custom` 重写整个文件。所以
  运行状态（生效范围、快照、错误、自检结果）放在 `/tmp/fullcone/`，与内核
  规则同生命周期。页面只有「保存并应用」提交 `amng_custom`。
- **页面不轮询 `start_apply.htm`**：固件的 apply 会写 `freeze_duck=15`，
  暂停 WAN 连通性检测。`cru` 任务 `fullcone_status` 每分钟刷新一次
  `status.json`，每个动词结束时也刷新。页面只读它。
- **WebUI 页面规约**：
  1. 全局函数和变量名必须先在固件 `www/*.js` 中查重。例如固件已用
     `refreshStatus`，重名会让 banner 图标失效。
  2. 骨架用原厂 `table.content` 三列与 `FormTitle` 卡片。
  3. 提交 `/start_apply.htm` 前只调无参 `showLoading()`。传秒数会启动第二条
     计时链，进度数到 200%。
  4. `/ext` 下给页面的文件用 `.htm` 或 `.json` 后缀。httpd 的
     `mime_handlers` 没有 `**.txt`。
- **Go 不认 POSIX TZ**：rc 环境的 `TZ` 是 `GMT-8` 这类规则，Go 默认退回
  UTC。运行时把 `TZ` 放进内存 TZif 的页脚交给 Go 解析（`runtime/tz.go`）。
- **卸载后的迟到进程不留东西**：日志写入从不建目录。延迟恢复进程醒来时，
  若插件目录已删，就直接退出。
