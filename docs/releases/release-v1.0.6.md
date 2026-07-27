## v1.0.6 服务无法启动 / STOPPED

### 现象
Install 后 sc query 显示 STOPPED，WIN32_EXIT_CODE 1066。

### 原因
1. LocalSystem 读不了 \\IP\share
2. 旧版 FileSystemWatcher 在 UNC 上抛错退出
3. StartupScan=false 时轮询误走“启动扫描”被跳过

### 修复
- UNC/失败时改为 poll-only，进程不退出
- 轮询独立扫目录（不依赖 StartupScan）
- 服务入口改为 Watch-DDL-Request-Service.ps1 自动重启
- 安装说明：服务登录账号改成有共享权限的用户

### 操作
1. 管理员 UNINSTALL-SERVICE.bat
2. 换 v1.0.6 覆盖
3. 管理员 INSTALL-SERVICE.bat
4. services.msc 改“登录”为域/本地账号后启动
