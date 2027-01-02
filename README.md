# L1FT

[打开网页版](https://l1ft.040905.xyz) · [Listen1 客户端](https://github.com/HBWuChang/listen1_xuan) · [传输核心库](https://github.com/HBWuChang/l1ft_core)

独立 Flutter Web 文件传输工具。使用现有 Listen1 账号登录，选择同账号的在线设备，
通过拖放、文件选择、粘贴图片或输入文字发送内容。接收方确认后开始传输。

- 登录仅在本页有效。刷新或关闭页面前请保存接收的文件或复制文本。
- 密码登录时可勾选「在此浏览器保存邮箱和密码」。登录成功后会加密保存在当前浏览器，下次打开时自动填入，仍需点击登录。能使用此浏览器的人也能使用已保存的密码，请只在个人设备上勾选。
- 取消勾选后成功登录，或使用邮箱验证码成功登录，会清除 L1FT 保存的邮箱和密码。登录失败不影响旧记录。浏览器自带的密码管理器单独管理其保存的密码。
- 文件内容加密中转。文件名、大小、设备名称和临时公钥在同账号私有频道内可见。
- 接收完成代表网页已收到数据。点击「保存」才会交给浏览器下载。
- 单次最多 128 个文件，文本最多 4 MiB。发送端可设置 1 到 64 路并发。
- 文件进度条按清单顺序显示各块的位置。发送时显示对方已确认的块，接收时显示已写入的块。中间的空隙表示这些位置还在等待传输或确认。
- 超过 16 MiB 的批次需要浏览器支持 OPFS 同步读写且有足够的可用空间。
  移除接收记录或退出登录会清理对应的临时文件。意外关闭的页面可能遗留缓存，
  支持 Web Locks 的浏览器会在下次打开网页时尝试清理。
- 顶部圆环每分钟更新，显示全站当天剩余请求数和运行时长中较低的比例。点击查看明细。
- Material 3 跟随系统深浅色，优先使用可用的浏览器系统强调色，默认种子为 #CAE250。

## 构建

使用 .fvmrc 指定的 Flutter 和它附带的 Dart。将二者加入 PATH 后执行以下命令。
构建时仅传入与中转服务对应的 Supabase **公开**客户端 key。不要传入服务端密钥。

```sh
flutter pub get
dart analyze
flutter test --platform chrome
SUPABASE_ANON_KEY='<public anon or publishable key>' ./tool/build.sh
```

输出在 `build/web`。构建脚本会生成 Flutter Wasm 页面和独立的 Dart Wasm Worker，
并为二者生成 JavaScript 回退版本。单独执行 flutter build web 不会编译传输 Worker。
如需自建 Supabase，可同时指定 SUPABASE_URL，并同步配置中转服务和 Realtime 策略。

## 中转服务

使用 listen1_xuan 的 [Cloudflare Worker](https://github.com/HBWuChang/listen1_xuan/tree/main/workers/file-transfer)。
需要包含网页票据支持的版本。部署时将两个仓库放在同级目录，网页和 Worker 同源。
`/v2/ticket` 发放短时票据，`/v2/web` 中转网页数据，`/quota` 查询用量估算。
原生客户端保留 `/v2`。详见该目录的 README。

## 许可

MPL-2.0。fonts/L1FT-Sans.ttf 是 [Noto Sans SC](https://github.com/google/fonts/tree/main/ofl/notosanssc)
的简体中文子集，按 [SIL OFL](fonts/OFL.txt) 分发。
