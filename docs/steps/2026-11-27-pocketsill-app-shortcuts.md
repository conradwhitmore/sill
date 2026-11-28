# PocketSill 主屏幕快捷方式

在 Mac mini 上运行 `Scripts/make-app.sh --pocketsill --install --open` 安装 Helper，运行 `Scripts/build-pocketsill-ios.sh` 构建 iPhone 客户端。脚本从本机读取远程登录的用户名、Bonjour 主机名和 SSH 主机公钥。iPhone 需要能解析这个 .local 地址并访问 Mac 的远程登录服务。

在 iPhone「快捷指令」中新建快捷指令，添加「打开 URL」动作，填入 `pocketsill:///remote-controller?name=ChatGPT`，将它命名为 ChatGPT 并添加到主屏幕。其他 App 也可以用名称或 Bundle ID。首次打开时，在 iPhone 输入 Mac 的登录密码。登录成功后密码保存在这台 iPhone 的钥匙串中。下次点图标即可连接，已有的共享会话会直接复用。

另建一个名为 macOS 的主屏幕快捷指令，URL 填入 `pocketsill:///remote-controller?name=macOS`。它打开原版 Sill 控制页，可使用窗口栏、触控板和应用列表。当前已有画面时会继续显示选中的窗口或桌面，当前没有画面时默认显示桌面。两个入口共用当前 Mac 登录和连接。

Mac 的「远程登录」通过 SSH 验证账户密码；同一条 SSH 连接承载屏幕画面、音频和触控输入。PocketSill Helper 通过当前 Mac 账户私有的 Unix socket 接入会话。Mac 的 Devices 设置中启用 **Allow app shortcuts to unlock this Mac** 后，锁屏时会调用当前账户的 `~/.local/bin/mac-unlock`。设备等待 Mac 确认解锁后才打开目标 App。切换到其他用户、注销或重启后尚未登录时，需要先进入该账户。

保持 Mac 端的 Virtual Display 开启，窗口会在虚拟显示器上适配 iPhone。最后一个设备断开时，Sill 将窗口放回原处。通过单 App 链接进入时，iPhone 横竖屏都只显示目标 App。点按、滑动和长按直接操作窗口。点到可编辑控件会弹出 iOS 键盘，竖屏时画面随键盘整体上移，键盘收起后归位，Mac 窗口始终保持完整竖屏尺寸。横屏时窗口随可用高度调整。双指轻点画面，可打开该 App 的菜单、切换它的窗口，或手动调出键盘。直接打开 PocketSill 时会恢复上次使用的入口，第一次默认 ChatGPT。
