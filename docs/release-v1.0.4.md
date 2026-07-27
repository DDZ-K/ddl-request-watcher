## v1.0.4 修复 candidates=0

真实路径是：
Line_192\yyyy\MM\dd\0100_1_1_1\partReceived\ES-1\Request_*.xml

旧版只认 Line_192\站位\partReceived，中间有日期层就会 candidates=0。

### WatchRoot 仍写到 Line_192
//10.179.248.17/alr/logfiles/DirectDataLink_Underfill/XML_Sorted/Line_192

OutputRoot:
C:/VI/VIxml

拷贝结果示例：
C:\VI\VIxml\2026\07\27\0100_1_1_1\partReceived\ES-1\Request_....xml
