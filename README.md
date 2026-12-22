# NCM 解封台

网易云音乐 `.ncm` 加密文件的**纯前端**解密工具，提取自 [ncm.worthsee.com](https://ncm.worthsee.com/) 的前端逻辑并重写为可读的原生 JS。转换全程在浏览器内存中完成，不联网、不上传。

## 文件

| 文件 | 说明 |
| --- | --- |
| `index.html` | 转换页面（UI + 交互逻辑，单文件） |
| `ncm-decrypt.js` | 解密核心库（NCM 解析 / AES / keybox / 标签写回 / ZIP 打包），无任何依赖 |

## 使用

直接用浏览器（Chrome / Edge / Safari / Firefox）打开 `index.html` 即可，无需服务器、无需构建。

1. 点击或把 `.ncm` 文件拖进投放区（支持多选）
2. 每个文件会解出为 **MP3 或 FLAC**（自动识别），并写回歌名 / 歌手 / 专辑 / 封面
3. 行内可直接试听、单个下载
4. 「下载全部」逐个下载；「打包成 ZIP」在浏览器里打一个 zip 一次性下载

## 提取出的功能

原站 `script.js` + `decrypt.js`（1.1MB 混淆 bundle）里实际用到的 NCM 能力，已全部用原生 JS 重新实现：

- **NCM 容器解析**：`CTENFDAM` 魔数 → RC4 密钥区（AES-128-ECB + XOR 0x64）→ 元数据区（XOR 0x63 → base64 → AES-128-ECB → `dj:{json}` / `{json}`，兼容 `mainMusic` 包装）→ 跳过封面头 → 音频区
- **音频解密**：由 RC4 密钥经 KSA 洗牌 + 重排生成 256 字节 keybox，音频第 i 字节 `^ keybox[i & 0xff]`
- **AES-128-ECB 解密**：WebCrypto 不支持 ECB，所以内置了一个精简 AES 实现（用原站写死的两把密钥）
- **格式识别**：`fLaC` → FLAC，`ID3` / `0xFFEx` → MP3，另兼容 Ogg / WAV；元数据里没有 format 字段时按魔数兜底
- **标签写回**：MP3 写 ID3v2.3（TIT2/TPE1/TALB，UTF-16LE，带 APIC 封面帧）；FLAC 改写 VORBIS_COMMENT 块（TITLE/ARTIST/ALBUM，保留其他注释），有封面时写 PICTURE 块
- **封面**：按元数据里的 `albumPic` 去拉取（自动 `https→`、`?param=500y500`，5 秒超时），失败静默跳过——与原站行为一致
- **界面**：拖放/点选批量转换、顺序队列、行内试听、单个下载、下载全部
- **ZIP 打包**：原站用 JSZip，这里用了一个约 80 行的 store-only ZIP 生成器（音频本就压不动，无需压缩），带 CRC32 和 UTF-8 文件名标志

超出原站的部分（原站没有的）：错误行内提示（坏文件不会静默消失）、非 `.ncm` 文件的提示、更完整的格式兜底、无「打赏/公众号」之类无关元素。

## 未包含（按需求）

原站的打赏弹层、公众号二维码、下载前的 cookie 拦截、访问日志上报等，全部去掉——只保留转换功能。原站客户端里还有 UC/KWM/XM/QMC/KGM/MGG 等其他平台格式的解码分支，本工具只做了 **NCM**（如需要可以照同样的套路扩展）。

## 测试

解密库可以在 Node 里直接跑：

```js
const fs = require('fs');
const NCM = require('./ncm-decrypt.js');
const r = await NCM.decryptFile('song.ncm', fs.readFileSync('song.ncm'));
// r = { title, artist, album, ext: 'flac'|'mp3', mime, fileName, data: Uint8Array, cover }
```

已验证：用 ffmpeg 生成的 FLAC/MP3 合成 NCM 样本，解出的音轨 MD5 与源文件一致；封面嵌入后 ffprobe 能识别为 attached picture；ZIP 可用 unzip 解开；原站 `decrypt.js` 与本实现对同一批样本输出一致。
