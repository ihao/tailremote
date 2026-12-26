# TailRemote · Headscale 2.5.0

2026-12-26 本机独立构建。基于 https://github.com/LewisOrton/tailremote/tree/v2.5.0 ，沿用 GNU AGPL v3 许可。此版本带有自行修改的 macOS 源码、Web 资源和构建脚本，采用本机签名。官方更新包不能覆盖此构建。

## 使用

- 直接运行此应用即可启动主机，关闭窗口后它保留在菜单栏。按 ⌘Q 退出主机。不要同时运行两个使用同一直连端口的主机。
- LAN / VPN 开关控制直连，默认端口为 7444。下拉框选择局域网或 VPN 地址。配对链接和二维码包含凭据，只分享给可信的设备。直连采用 HTTP，请只在可信内网或加密 VPN 内配对。点击更换配对码会断开当前直连会话。应用读取和保存本版直连配置与本机管理凭据时使用 macOS 登录钥匙串。
- 屏幕共享、键鼠控制需要在系统设置的隐私与安全性中分别授权此应用。授权后若状态未更新，请退出并重开。需要音频时按系统提示操作。登录时启动和远程解锁由用户在此版窗口底部单独选择。
- Tailscale 标签显示当前受信任网络中 Tailscale 可见的设备，支持手动与自动刷新。无设备证书时使用已配对的 VPN 直连。列表与远控状态独立。没有 Tailscale 时局域网共享仍可用。
- 仅回环的管理服务位于 127.0.0.1 的 17582 端口。应用包内 Contents/MacOS/TailRemoteHeadscale 支持 --check 脱敏自检，--test-parser 离线测试，以及原生主机的 direct、display 等子命令。status 和 direct 命令可能显示凭据，勿将输出发给他人。

## 构建

在 Apple Silicon Mac 上解压 Source.tar.gz，安装 Xcode 命令行工具和 CMake 3.31。运行 `bash build-headscale.sh`。构建脚本使用 Mbed TLS 3.6.8 官方源码并核验 SHA-256，在 release 生成独立应用。源代码中的本地身份、登录项、可选的锁屏组件、直连配置、设备发现、界面与 Web 语言包已针对本网络修改。应用包含内置网页、屏幕、音视频、输入、剪贴板、传输、虚拟显示器与 WebRTC 模块。不会下载或启动另一个远控主机。

网络配置仅留在本机。构建时可在项目根目录放置已忽略的 .headscale-local.plist，其 Name 和 MagicDNSSuffix 对应 Tailscale 的 CurrentTailnet。不要提交实际网络信息或分发带有本地配置的应用。
