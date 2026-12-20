# rtlplayground-build

RTLPlayground 交换机固件云编译仓库。**不 fork 上游代码**：本仓库只放
workflow、机型清单、内嵌启动配置和本地 patch；编译时 workflow fresh
checkout 上游源码，套上这里的配置/patch 后构建并发布 Release。

## 两个 workflow

| Workflow | 上游 | 机型范围 | 内嵌配置 | Patch |
|---|---|---|---|---|
| `build-jzhou.yml` | [jzhou404gmail/RTLPlayground](https://github.com/jzhou404gmail/RTLPlayground)（机型支持分支，v0.1.15） | `machine/*.c` 全部 target | `config/config-jzhou.txt` | `patches/jzhou/*.patch` |
| `build-firmware.yml` | [RTLPlayground/firmware](https://github.com/RTLPlayground/firmware)（官方上游） | `machines.json` 全部 90 个 target | `config/config-firmware.txt` | `patches/firmware/*.patch` |

两个 workflow 共用 `scripts/build.sh`，逻辑一致：

1. `prepare` job：checkout 上游、枚举全部机型生成 matrix，并构建一次
   上游打过补丁的 SDCC 存入 `actions/cache`（key 按 `sdcc/*` 内容哈希，
   上游换 SDCC 补丁自动失效）
2. `build` job：matrix 并行（最多 20 个），每机型一个 job，Debian trixie
   容器装依赖、恢复 SDCC 缓存、套 `patches/<source>/*.patch`
   （套不上直接失败，不静默跳过；套完在上游树里 commit，避免版本号带
   `-dirty`），然后 `make CI=1 MACHINE=<target> CONFIG=<本仓库配置>`，
   再跑 `make -C installer` 生成 OEM 网页升级一键安装镜像
3. `release` job：汇总全部产物发布 Release
   （tag：`<source>-<UTC时间>-<上游短哈希>`），并只清理自己前缀的旧
   Release、保留最新 10 个，不动另一个 workflow 的。
   个别机型编译失败不阻塞发布，Release 说明里会写实际成功数，
   失败详情看 Actions 运行记录；一个都没编出来则不发布。

## 怎么改

- **机型范围**：默认编全部机型。手动触发时可用 `machines` 输入只编
  指定机型（逗号分隔）。jzhou workflow 默认对全部机型加
  `FLASH_NO_DIO=1`（单比特闪存读，Boya 闪存必需、其它闪存也支持，
  只是少了 Dual-I/O 提速），手动触发时可关掉。
- **改内嵌默认配置**：改 `config/config-*.txt`（目前为 `ip dhcp` +
  默认密码 `1234`；jzhou 用加盐哈希 `passwd_hash`，官方上游只认明文
  `passwd`，两边密码一致）。
  注意：升级会保留机器上已保存的启动配置，内嵌配置只在全新刷机或
  恢复出厂后生效。
- **加本地修改**：把 patch 放进 `patches/jzhou/` 或 `patches/firmware/`，
  按文件名字母序应用。
- 改动上述文件并 push，会自动触发对应 workflow 并发布 Release；
  手动触发时可关掉 `publish_release` 只出 artifact。

## 产物

每个机型两个文件：

- `<source>-rtlplayground-<版本>-<上游哈希>-<target>.bin`（512 KiB）：
  已在跑 RTLPlayground 时从 Web 界面升级，或编程器直刷。
- `<source>-rtlplayground-oem-upgrade-<上游哈希>-<target>.bin`：
  原厂网管固件的"固件升级"页一键安装镜像，**按机型一一对应，不要混用**。

另有 `BUILD-INFO-<source>.txt`（上游 commit、机型清单）和
`SHA256SUMS-<source>.txt`。

## 注意

- 机型选错刷进去可能变砖，刷前先备份原厂闪存；以 PCB 丝印为准，
  不要以零售型号为准。
- 内嵌默认密码为 `1234`（与 jzhou 分支一致），首次登录后请立即改密。
