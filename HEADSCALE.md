# TailRemote · Headscale for macOS

[ahao](https://github.com/ihao/tailremote/tree/ahao) 维护独立 macOS 主机。[main](https://github.com/ihao/tailremote/tree/main) 由仓库所有者定期从官方同步。初始改动基于 [TailRemote v2.5.0](https://github.com/LewisOrton/tailremote/releases/tag/v2.5.0)，保留上游历史和 AGPL v3 许可。定制功能集中在 macOS。Windows、Linux 主机及 Web 查看器继续跟随上游。

当前同步到 [main 的 v2.5.1 提交](https://github.com/ihao/tailremote/commit/aeb64bb4d9c464598ba08d858b5579ca5a609117)，本地构建号为 25101。支持上游的局域网设备标识 `deviceId`。设备列表按当前账号和 Tailscale 节点识别设备，旧版主机没有提供 `deviceId` 时仍可显示和配对。网页版已移除唤醒列表，Mac 主窗口仍保留唤醒功能。

## 使用

1. 启动 TailRemote · Headscale。需要录屏或控制时为此应用授权。菜单栏主机在窗口关闭后仍运行，⌘Q 退出。登录项、可选解锁组件、钥匙串及本机管理接口独立，管理服务只绑定回环 TCP 17582。避免两套主机同时占用同一共享端口。
2. 可在 Tailscale 里切换账号，或在主窗口「账号」中选择一个已登录账号。应用自动跟随当前账号。官方网络由本机控制地址及 DNS 后缀共同识别。已有的私有预设和之前信任的网络都会保留。首次进入其他自建网络时可先查看清单，确认后点击「信任当前账号」启用服务检查。设备发现继续依赖本机 Tailscale，不需要另一套 TailRemote。局域网共享可单独使用。自建网络的设备证书可选。
3. 「我的设备」显示当前账号下本机 Tailscale 可见的成员，包括离线设备和仅展示的设备。仅主动检查同账号、无标签、在线、有可用 VPN IPv4 的 Mac、Windows、Linux 桌面。默认每 30 秒刷新，也可按 ⌘R。优先验证 HTTPS 7443 的设备接口，再检查 LAN / VPN 配对页。未开启远控的设备仍保留在列表中。
4. 点击设备旁的「…」设置该设备的配对端口，默认 7444。没有 HTTPS 网卡信息时，可填入可信网卡的 MAC 和私有 IPv4/前缀供离线唤醒使用，例如 192.168.1.20/24。需要硬件支持并有同网段发送端，或有已验证的同网段 HTTPS 中继。两栏留空恢复自动发现。端口、网卡和名称缓存按网络、账号、本机节点及对端节点隔离。
5. LAN / VPN 使用 HTTP 配对，仅在可信局域网或加密 VPN 中使用。链接和二维码包含配对凭据。复制后 60 秒若剪贴板未变化则清除。换码会断开当前直连会话。不要在问题报告中粘贴 status、direct 的原始输出。

### 设备刷新

点击主窗口左下角齿轮或菜单栏「设置…」（⌘,），输入 5 至 3600 之间的整数秒数并保存。间隔立即生效，重启后保留。「恢复默认」会把输入框重置为 30 秒，保存后生效。取消不会更改间隔。

窗口打开时定时检查设备。关闭窗口后按同一间隔同步账号。打开窗口、菜单或网络状态变化也可能触发检查。本机权限和会话检查保持 2 秒一次。刷新期间，同一账号下地址、端口和授权均未改变的在线设备保留上次探测结果。离线、移除、账号切换或授权变化会立即按新清单更新。

服务响应耗时为探测请求耗时。P2P、DERP 和节点中继由 Tailscale 状态提供，路径缺失时显示未知。配对页可达不代表已经观看，HTTPS 的查看状态来自原版设备接口，直连配对页不请求或保存远端凭据。LAN / VPN 访问者不能通过 /api/peers 获取设备列表。

## 构建与测试

Apple Silicon Mac，Xcode 或命令行开发工具、CMake 3.31 和 Python 3。首次构建需要取得并验证 Mbed TLS 3.6.8 源码。默认本地临时签名，选择空输出目录以避免覆盖。可通过「账号」切换已登录的账号。仅私人构建可用已忽略的 .headscale-local.plist 预设 Name、MagicDNSSuffix，内容对应 Tailscale 的 CurrentTailnet。不要提交或公开带此配置的构建。

```bash
bash build-headscale.sh
host="release/TailRemote · Headscale.app/Contents/MacOS/TailRemoteHeadscale"
"$host" --test-parser
node --test tests/*.test.mjs
python3 -m unittest tests/macos/test_ahao_follow.py tests/macos/test_release_contract.py
```

- 完整 Xcode 下运行 `bash swift-task.sh test --filter HostHTTPServerTests`。离线自测覆盖发现、网络归属、端口、路径、延迟、缓存、模拟唤醒、配对和更新来源。可用 `--check-network` 只读检查已信任网络中的同账号桌面服务，`--check` 检查运行中主机。
- 发布前用现有两台设备验证跨机画面、音频、键鼠、剪贴板、文件传输、虚拟显示器和重连。验收唤醒、配对码变更、权限和钥匙串保持情况。保留上一版以便回退。更新检查使用[独立发布渠道](updates/README.md)，不会安装官方应用包。
- 分支维护脚本要求 Git 2.38+ 和 Python 3.9+。本地状态检查运行 `python3 scripts/ahao-follow.py`。增加 `--fetch` 仅从 ihao/tailremote 获取 main 与 ahao。脚本不改工作树、不提交也不推送。

## 跟进 main

| 结果 | 处理方式 |
|---|---|
| current | main 已被 ahao 包含 |
| review | 在独立工作树从 origin/ahao 新建集成分支，检查主线新增功能、依赖及兼容性，合并已核对的 main 提交并运行回归测试 |
| conflicts | 优先审查冲突和双方修改的文件，保留节点可见性、安全边界、独立签名和更新渠道 |
| 检查失败 | 核对远端及权限，不能视为已同步 |

复核新增源码和构建脚本后再运行。合并只面向 ahao，避免重写历史，避免向 main 或官方仓库回推。变更清单、测试结果与残余风险随每次跟进记录。当前分支不使用官方发布工作流发布定制安装包。
