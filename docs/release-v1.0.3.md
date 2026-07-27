## v1.0.3 UNC 直接用 IP（不用映射盘）

### 推荐 config.json
```json
{
  "WatchRoot": "//10.179.248.16/alr/logfiles/DirectDataLink_Underfill/XML_Sorted/Line_192",
  "OutputRoot": "C:/VI/VIxml",
  "StationIds": ["0100_1_1_1"]
}
```

JSON 双反斜杠写法：
WatchRoot = \\10.179.248.16\alr\logfiles\DirectDataLink_Underfill\XML_Sorted\Line_192

- 必须指到 Line_192 层
- UNC 自动约 15 秒轮询
- 服务模式请用 UNC，不要用仅当前用户的 Y: 映射
- IP 若是 .17 自行改数字
