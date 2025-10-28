# Azure Blob Storage 使用 Blobfuse2 挂载到 Azure Linux VM 完整指南

本文档详细记录了在 Azure 中国区（21Vianet）Linux VM 上配置 Blobfuse2 挂载 Azure Blob Storage 的完整步骤。

## 目录

- [环境信息](#环境信息)
- [前置准备](#前置准备)
- [安装步骤](#安装步骤)
- [配置文件详解](#配置文件详解)
- [开机自动挂载配置](#开机自动挂载配置)
- [验证与测试](#验证与测试)
- [常见问题排查](#常见问题排查)

---

## 环境信息

- **Azure Region**: China North 3 (21Vianet)
- **VM OS**: Ubuntu 22.04 LTS
- **VM 用户**: azureuser (UID: 1000, GID: 1000)
- **存储账户**: your-storage-account-name
- **容器名称**: your-container-name
- **挂载点**: /mnt/blobfuse2
- **认证方式**: SAS Token

---

## 前置准备

### 1. Azure Blob Storage 准备

在 Azure Portal 中完成以下操作：

1. **创建或使用现有存储账户**
   - 存储账户名：`your-storage-account-name`
   - 终结点：`https://your-storage-account-name.blob.core.chinacloudapi.cn`

2. **创建容器**
   - 容器名：`your-container-name`
   - 访问级别：可以设置为私有或公共（根据需求）

3. **生成 SAS Token**
   - 导航到：存储账户 → 容器 → 生成 SAS
   - 权限：读取(r)、添加(a)、创建(c)、写入(w)、删除(d)、列出(l)
   - 有效期：根据需要设置（建议至少 1 年用于生产环境）
   - 协议：仅 HTTPS
   - 复制生成的 SAS token（包括开头的 `?`）

**SAS Token 示例：**
```
?sp=racwdl&st=YYYY-MM-DDTHH:MM:SSZ&se=YYYY-MM-DDTHH:MM:SSZ&spr=https&sv=YYYY-MM-DD&sr=c&sig=YOUR_SIGNATURE_HERE
```

### 2. VM 准备

SSH 连接到 Azure Linux VM：
```bash
ssh -i ~/.ssh/your-private-key azureuser@<YOUR_VM_PUBLIC_IP>
```

---

## 安装步骤

### 步骤 1: 安装 Blobfuse2

#### 1.1 添加 Microsoft 软件源

```bash
# 导入 Microsoft GPG 密钥
curl -fsSL https://packages.microsoft.com/keys/microsoft.asc | sudo gpg --dearmor -o /usr/share/keyrings/microsoft-prod.gpg

# 添加 apt 源（Ubuntu 22.04）
echo "deb [arch=amd64 signed-by=/usr/share/keyrings/microsoft-prod.gpg] https://packages.microsoft.com/ubuntu/22.04/prod jammy main" | sudo tee /etc/apt/sources.list.d/microsoft-prod.list
```

#### 1.2 安装软件包

```bash
# 更新软件源
sudo apt-get update

# 安装 fuse3 和 blobfuse2
sudo apt-get install -y fuse3 blobfuse2
```

⚠️ **注意**: 如果遇到 `dpkg` 锁定问题（被 unattended-upgr 占用），请等待自动升级完成或参考[常见问题排查](#常见问题排查)。

#### 1.3 验证安装

```bash
blobfuse2 --version
which blobfuse2
```

### 步骤 2: 创建必要的目录

```bash
# 创建挂载点
sudo mkdir -p /mnt/blobfuse2

# 创建本地缓存目录
sudo mkdir -p /mnt/blobfuse2_cache
sudo chmod 777 /mnt/blobfuse2_cache
```

### 步骤 3: 创建配置文件

在用户家目录创建配置文件：

```bash
cd ~
nano config.yaml
```

将以下内容粘贴到 `config.yaml`（**请替换 SAS token**）：

```yaml
# Blobfuse2 配置文件
version: 2

# 日志配置
logging:
  type: syslog
  level: log_info

# 启用的组件
components:
- libfuse
- file_cache
- attr_cache
- azstorage

# FUSE 配置
libfuse:
  attribute-expiration-sec: 120
  entry-expiration-sec: 120
  negative-entry-expiration-sec: 240

# 文件缓存配置
file_cache:
  path: /mnt/blobfuse2_cache
  timeout: 1800
  max_size_mb: 10240
  cleanup_on_unmount: true
  parallel_downloads: 8

# 属性缓存
attr_cache:
  timeout_sec: 120

# Azure 存储访问配置
azstorage:
  type: block
  account-name: your-storage-account-name
  endpoint: https://your-storage-account-name.blob.core.chinacloudapi.cn
  mode: sas
  container: your-container-name
  sas: "?sp=racwdl&st=YYYY-MM-DDTHH:MM:SSZ&se=YYYY-MM-DDTHH:MM:SSZ&spr=https&sv=YYYY-MM-DD&sr=c&sig=YOUR_SAS_SIGNATURE_HERE"
  subdirectory: ""

# 挂载选项
mount_options:
  allow_other: true
  uid: 1000
  gid: 1000
  umask: 22
```

**重要配置说明：**
- `sas`: 替换为您生成的实际 SAS token
- `uid: 1000`: 用户的 UID（使用 `id username` 查看）
- `gid: 1000`: 用户的 GID
- `max_size_mb: 10240`: 本地缓存 10GB（根据磁盘空间调整）

保存文件：`Ctrl + O`，然后 `Enter`，退出：`Ctrl + X`

### 步骤 4: 手动测试挂载

```bash
# 手动挂载
sudo blobfuse2 mount /mnt/blobfuse2 --config-file=~/config.yaml

# 验证挂载
df -h /mnt/blobfuse2
ls -l /mnt/blobfuse2

# 测试写入
echo "Hello Azure Blob Storage" > /mnt/blobfuse2/test.txt
cat /mnt/blobfuse2/test.txt
```

如果一切正常，继续配置开机自动挂载。

---

## 配置文件详解

### 关键配置项说明

#### 1. 日志配置
```yaml
logging:
  type: syslog          # 日志输出到系统日志
  level: log_info       # 日志级别：log_off, log_crit, log_err, log_warning, log_info, log_debug
```

#### 2. 文件缓存
```yaml
file_cache:
  path: /mnt/blobfuse2_cache     # 本地缓存路径
  timeout: 1800                   # 缓存过期时间（秒）
  max_size_mb: 10240             # 最大缓存 10GB
  cleanup_on_unmount: true        # 卸载时清理缓存
  parallel_downloads: 8           # 并行下载数
```

#### 3. 认证配置
```yaml
azstorage:
  mode: sas                       # 认证模式：sas, key, msi
  sas: "?sp=racwdl&..."          # SAS token（完整字符串，包括 ?）
```

**其他认证模式：**
- `mode: key` + `account-key: "YOUR_ACCOUNT_KEY_HERE"` - 使用存储账户密钥
- `mode: msi` - 使用托管标识（需要 VM 配置 MSI）

#### 4. 挂载选项
```yaml
mount_options:
  allow_other: true   # 允许其他用户访问
  uid: <文件所有者 UID> # 文件所有者 UID
  gid: <文件所属组 GID> # 文件所属组 GID
  umask: 22           # 文件权限掩码（新文件权限 644，目录 755）
```

---

## 开机自动挂载配置

### 方法：使用 systemd 服务（推荐）

#### 步骤 1: 创建 systemd 服务文件

```bash
sudo nano /etc/systemd/system/blobfuse2.service
```

添加以下内容：

```ini
[Unit]
Description=Mount Azure Blob Storage with blobfuse2
After=network-online.target
Wants=network-online.target

[Service]
Type=forking
ExecStart=/usr/bin/blobfuse2 mount /mnt/blobfuse2 --config-file=/home/azureuser/config.yaml
ExecStop=/usr/bin/fusermount -u /mnt/blobfuse2
Restart=on-failure
User=root

[Install]
WantedBy=multi-user.target
```

**配置说明：**
- `User=root`: systemd 服务必须以 root 运行（挂载操作需要特权）
- `Type=forking`: blobfuse2 会 fork 到后台运行
- `Restart=on-failure`: 失败时自动重启

保存并退出。

#### 步骤 2: 启用并启动服务

```bash
# 重新加载 systemd 配置
sudo systemctl daemon-reload

# 启用开机自启
sudo systemctl enable blobfuse2.service

# 立即启动服务
sudo systemctl start blobfuse2.service

# 检查服务状态
sudo systemctl status blobfuse2.service
```

#### 步骤 3: 验证

```bash
# 检查挂载状态
mount | grep blobfuse2
df -h /mnt/blobfuse2

# 测试访问（不需要 sudo）
ls /mnt/blobfuse2
echo "Auto mount test" > /mnt/blobfuse2/autotest.txt
```

#### 步骤 4: 重启测试

```bash
# 重启 VM
sudo reboot

# 重新连接后验证
ssh -i ~/.ssh/your-private-key azureuser@<YOUR_VM_PUBLIC_IP>
df -h /mnt/blobfuse2
ls /mnt/blobfuse2
```

---

## 验证与测试

### 1. 基本验证

```bash
# 查看挂载信息
df -h /mnt/blobfuse2
mount | grep blobfuse2

# 查看文件权限
ls -ld /mnt/blobfuse2

# 列出文件
ls -lh /mnt/blobfuse2
```

### 2. 读写测试

```bash
# 创建测试文件
dd if=/dev/zero of=/mnt/blobfuse2/test_100mb.dat bs=1M count=100

# 查看文件
ls -lh /mnt/blobfuse2/test_100mb.dat

# 读取测试
cat /mnt/blobfuse2/test_100mb.dat > /dev/null

# 删除测试文件
rm /mnt/blobfuse2/test_100mb.dat
```

### 3. 验证存储容量

虽然 `df` 可能显示虚拟大小（如 22G），实际可用空间取决于 Azure Blob Storage 配额：

```bash
df -h /mnt/blobfuse2
# Filesystem      Size  Used Avail Use% Mounted on
# blobfuse2        22G  4.0K   22G   1% /mnt/blobfuse2
```

**实际容量限制：**
- 标准存储账户：**5 PB**（5000 TB）
- 单个 Block Blob：最大 **190.7 TiB**

### 4. 性能测试

```bash
# 写入性能测试
dd if=/dev/zero of=/mnt/blobfuse2/test_1gb.dat bs=1M count=1024 status=progress

# 读取性能测试
dd if=/mnt/blobfuse2/test_1gb.dat of=/dev/null bs=1M status=progress
```

---

## 常见问题排查

### 问题 1: apt-get 被锁定

**错误信息：**
```
E: Could not get lock /var/lib/dpkg/lock-frontend. It is held by process 1885 (unattended-upgr)
```

**解决方案：**
```bash
# 等待自动升级完成（推荐）
ps aux | grep unattended-upgr

# 或强制终止（谨慎使用）
sudo kill <PID>
sudo rm /var/lib/dpkg/lock-frontend
sudo rm /var/lib/dpkg/lock
sudo dpkg --configure -a
```

### 问题 2: blobfuse2 包找不到

**错误信息：**
```
E: Unable to locate package blobfuse2
```

**解决方案：**
确保正确添加 Microsoft 软件源并更新：
```bash
sudo apt-get update
sudo apt-cache search blobfuse2
```

### 问题 3: 日志级别错误

**错误信息：**
```
Error: invalid log level [couldn't parse "INFO" into a "LogLevel"]
```

**解决方案：**
使用小写格式：`log_info`，而不是 `INFO`。

有效值：
- `log_off`
- `log_crit`
- `log_err`
- `log_warning`
- `log_info`
- `log_debug`

### 问题 4: libcurl 组件未注册

**错误信息：**
```
Error: failed to initialize new pipeline [config error in Pipeline [component libcurl not registered]]
```

**解决方案：**
使用 `libfuse` 而不是 `libcurl`：
```yaml
components:
- libfuse  # 正确
- file_cache
- attr_cache
- azstorage
```

### 问题 5: 账户名未提供

**错误信息：**
```
Error: failed to initialize new pipeline [config error in azstorage [account name not provided]]
```

**解决方案：**
使用连字符格式：
```yaml
azstorage:
  account-name: your-storage-account-name  # 正确：使用连字符
  # 错误：account_name（下划线）
```

### 问题 6: 托管标识认证失败

**错误信息：**
```
Error: failed to authenticate azstorage credentials with error [ManagedIdentityCredential: failed to authenticate]
```

**解决方案：**
- 如果不使用托管标识，必须明确指定认证模式：
```yaml
azstorage:
  mode: sas  # 或 key
  sas: "?sp=..."
```

### 问题 7: 权限被拒绝

**错误信息：**
```
ls: cannot access '/mnt/blobfuse2': Permission denied
```

**解决方案：**
检查并修正 config.yaml 中的 uid/gid：
```bash
# 查看用户 ID
id username

# 更新 config.yaml
mount_options:
  uid: 1000  # 使用实际的 UID
  gid: 1000  # 使用实际的 GID
```

### 问题 8: SAS Token 过期

**错误信息：**
挂载后无法访问文件，或返回认证错误。

**解决方案：**
1. 重新生成 SAS token（设置更长有效期）
2. 更新 config.yaml
3. 重启服务：
```bash
sudo systemctl restart blobfuse2.service
```

### 问题 9: fallocate 不支持

**错误信息：**
```
fallocate: fallocate failed: Operation not supported
```

**解决方案：**
blobfuse2（对象存储）不支持 `fallocate`，使用 `dd` 代替：
```bash
dd if=/dev/zero of=/mnt/blobfuse2/test.dat bs=1M count=100
```

### 问题 10: 查看日志

```bash
# 查看 systemd 服务日志
sudo journalctl -u blobfuse2.service -n 50 -f

# 查看系统日志
sudo tail -f /var/log/syslog | grep blobfuse2
```

---

## 卸载与清理

### 手动卸载

```bash
# 卸载挂载点
sudo fusermount -u /mnt/blobfuse2

# 或使用 umount
sudo umount /mnt/blobfuse2
```

### 停止自动挂载服务

```bash
# 停止服务
sudo systemctl stop blobfuse2.service

# 禁用开机自启
sudo systemctl disable blobfuse2.service

# 删除服务文件（可选）
sudo rm /etc/systemd/system/blobfuse2.service
sudo systemctl daemon-reload
```

### 完全卸载 blobfuse2

```bash
sudo apt-get remove --purge blobfuse2
sudo apt-get autoremove
```

---

## 安全最佳实践

1. **保护配置文件**
   ```bash
   chmod 600 ~/config.yaml
   ```

2. **使用短期 SAS Token**
   - 生产环境建议使用 1 年有效期
   - 测试环境可以使用更短时间
   - 定期轮换 SAS token

3. **限制 SAS Token 权限**
   - 只授予必要的权限（如只读场景只给 `rl` 权限）

4. **使用托管标识（推荐）**
   - 为 VM 启用系统分配的托管标识
   - 授予存储账户的 RBAC 角色
   - 使用 `mode: msi` 配置

5. **监控访问日志**
   ```bash
   sudo journalctl -u blobfuse2.service
   ```

---

## 性能优化建议

1. **调整并行下载数**
   ```yaml
   file_cache:
     parallel_downloads: 16  # 根据网络带宽调整
   ```

2. **增加缓存大小**
   ```yaml
   file_cache:
     max_size_mb: 20480  # 20GB（根据可用磁盘空间）
   ```

3. **调整缓存过期时间**
   ```yaml
   file_cache:
     timeout: 3600  # 1 小时
   attr_cache:
     timeout_sec: 240  # 4 分钟
   ```

4. **使用加速网络的 VM**
   - 选择支持加速网络的 VM SKU
   - 在 VM 创建时启用加速网络

---

## 参考资料

- [Blobfuse2 官方文档](https://github.com/Azure/azure-storage-fuse)
- [Azure Blob Storage 文档](https://docs.azure.cn/zh-cn/storage/blobs/)
- [Azure 中国区特定配置](https://docs.azure.cn/)
- [SAS Token 详解](https://docs.azure.cn/zh-cn/storage/common/storage-sas-overview)

---

## 更新日志

- **2025-10-28**: 初始版本，完成 blobfuse2 在 Azure 21Vianet 环境的完整配置

---

## 许可证

MIT License

---

## 作者

- GitHub: [@your-github-username](https://github.com/your-github-username)
- Repository: [your-repository-name](https://github.com/your-github-username/your-repository-name)
