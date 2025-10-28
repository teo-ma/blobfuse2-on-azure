#!/bin/bash

# Blobfuse2 自动安装和配置脚本
# 适用于 Ubuntu 22.04 LTS on Azure China (21Vianet)
# 作者: Your Name
# 日期: 2025-10-28

set -e  # 遇到错误立即退出

echo "========================================"
echo "Blobfuse2 自动安装和配置脚本"
echo "========================================"
echo ""

# 颜色定义
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# 检查是否为 root 用户
if [ "$EUID" -ne 0 ]; then 
   echo -e "${RED}请使用 sudo 运行此脚本${NC}"
   exit 1
fi

# 获取实际运行脚本的用户（即使用 sudo）
ACTUAL_USER=${SUDO_USER:-$USER}
ACTUAL_HOME=$(eval echo ~$ACTUAL_USER)
ACTUAL_UID=$(id -u $ACTUAL_USER)
ACTUAL_GID=$(id -g $ACTUAL_USER)

echo -e "${GREEN}当前用户: $ACTUAL_USER${NC}"
echo -e "${GREEN}UID: $ACTUAL_UID, GID: $ACTUAL_GID${NC}"
echo ""

# 步骤 1: 安装 Blobfuse2
echo -e "${YELLOW}步骤 1: 安装 Blobfuse2...${NC}"

# 检查是否已安装
if command -v blobfuse2 &> /dev/null; then
    echo -e "${GREEN}Blobfuse2 已安装，版本: $(blobfuse2 --version)${NC}"
else
    echo "添加 Microsoft 软件源..."
    curl -fsSL https://packages.microsoft.com/keys/microsoft.asc | gpg --dearmor -o /usr/share/keyrings/microsoft-prod.gpg
    
    echo "deb [arch=amd64 signed-by=/usr/share/keyrings/microsoft-prod.gpg] https://packages.microsoft.com/ubuntu/22.04/prod jammy main" | tee /etc/apt/sources.list.d/microsoft-prod.list
    
    echo "更新软件源..."
    apt-get update
    
    echo "安装 fuse3 和 blobfuse2..."
    apt-get install -y fuse3 blobfuse2
    
    echo -e "${GREEN}Blobfuse2 安装完成！${NC}"
fi

echo ""

# 步骤 2: 创建目录
echo -e "${YELLOW}步骤 2: 创建挂载点和缓存目录...${NC}"

mkdir -p /mnt/blobfuse2
mkdir -p /mnt/blobfuse2_cache
chmod 777 /mnt/blobfuse2_cache

echo -e "${GREEN}目录创建完成${NC}"
echo ""

# 步骤 3: 配置文件
echo -e "${YELLOW}步骤 3: 创建配置文件...${NC}"

if [ -f "$ACTUAL_HOME/config.yaml" ]; then
    echo -e "${YELLOW}配置文件已存在: $ACTUAL_HOME/config.yaml${NC}"
    read -p "是否覆盖？(y/N) " -n 1 -r
    echo
    if [[ ! $REPLY =~ ^[Yy]$ ]]; then
        echo "跳过配置文件创建"
    else
        rm "$ACTUAL_HOME/config.yaml"
    fi
fi

if [ ! -f "$ACTUAL_HOME/config.yaml" ]; then
    echo "请输入以下信息:"
    read -p "存储账户名称 [your-storage-account-name]: " ACCOUNT_NAME
    ACCOUNT_NAME=${ACCOUNT_NAME:-your-storage-account-name}
    
    read -p "容器名称 [your-container-name]: " CONTAINER_NAME
    CONTAINER_NAME=${CONTAINER_NAME:-your-container-name}
    
    read -p "存储终结点 [https://your-storage-account-name.blob.core.chinacloudapi.cn]: " ENDPOINT
    ENDPOINT=${ENDPOINT:-https://your-storage-account-name.blob.core.chinacloudapi.cn}
    
    echo ""
    echo -e "${YELLOW}请输入 SAS Token（包括开头的 ?）:${NC}"
    read -p "SAS Token: " SAS_TOKEN
    
    if [ -z "$SAS_TOKEN" ]; then
        echo -e "${RED}错误: SAS Token 不能为空${NC}"
        exit 1
    fi
    
    # 创建配置文件
    cat > "$ACTUAL_HOME/config.yaml" << EOF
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
  account-name: $ACCOUNT_NAME
  endpoint: $ENDPOINT
  mode: sas
  container: $CONTAINER_NAME
  sas: "$SAS_TOKEN"
  subdirectory: ""

# 挂载选项
mount_options:
  allow_other: true
  uid: $ACTUAL_UID
  gid: $ACTUAL_GID
  umask: 22
EOF
    
    chown $ACTUAL_USER:$ACTUAL_USER "$ACTUAL_HOME/config.yaml"
    chmod 600 "$ACTUAL_HOME/config.yaml"
    
    echo -e "${GREEN}配置文件已创建: $ACTUAL_HOME/config.yaml${NC}"
fi

echo ""

# 步骤 4: 测试挂载
echo -e "${YELLOW}步骤 4: 测试挂载...${NC}"

# 检查是否已挂载
if mount | grep -q "/mnt/blobfuse2"; then
    echo -e "${YELLOW}检测到已挂载，先卸载...${NC}"
    fusermount -u /mnt/blobfuse2 || umount /mnt/blobfuse2 || true
fi

echo "执行挂载..."
if blobfuse2 mount /mnt/blobfuse2 --config-file="$ACTUAL_HOME/config.yaml"; then
    echo -e "${GREEN}挂载成功！${NC}"
    echo ""
    df -h /mnt/blobfuse2
    echo ""
    ls -ld /mnt/blobfuse2
else
    echo -e "${RED}挂载失败，请检查配置${NC}"
    exit 1
fi

echo ""

# 步骤 5: 配置 systemd 服务
echo -e "${YELLOW}步骤 5: 配置开机自动挂载...${NC}"

read -p "是否配置开机自动挂载？(Y/n) " -n 1 -r
echo
if [[ ! $REPLY =~ ^[Nn]$ ]]; then
    # 先卸载
    fusermount -u /mnt/blobfuse2 || umount /mnt/blobfuse2 || true
    
    # 创建 systemd 服务文件
    cat > /etc/systemd/system/blobfuse2.service << EOF
[Unit]
Description=Mount Azure Blob Storage with blobfuse2
After=network-online.target
Wants=network-online.target

[Service]
Type=forking
ExecStart=/usr/bin/blobfuse2 mount /mnt/blobfuse2 --config-file=$ACTUAL_HOME/config.yaml
ExecStop=/usr/bin/fusermount -u /mnt/blobfuse2
Restart=on-failure
User=root

[Install]
WantedBy=multi-user.target
EOF
    
    # 重新加载并启用服务
    systemctl daemon-reload
    systemctl enable blobfuse2.service
    systemctl start blobfuse2.service
    
    echo ""
    echo -e "${GREEN}systemd 服务已配置并启动${NC}"
    echo ""
    
    # 等待服务启动
    sleep 2
    
    # 检查服务状态
    systemctl status blobfuse2.service --no-pager
    
    echo ""
    echo -e "${GREEN}验证挂载:${NC}"
    df -h /mnt/blobfuse2
    ls -l /mnt/blobfuse2
fi

echo ""
echo "========================================"
echo -e "${GREEN}安装和配置完成！${NC}"
echo "========================================"
echo ""
echo "挂载点: /mnt/blobfuse2"
echo "配置文件: $ACTUAL_HOME/config.yaml"
echo "缓存目录: /mnt/blobfuse2_cache"
echo ""
echo "管理命令:"
echo "  查看状态: sudo systemctl status blobfuse2.service"
echo "  启动服务: sudo systemctl start blobfuse2.service"
echo "  停止服务: sudo systemctl stop blobfuse2.service"
echo "  重启服务: sudo systemctl restart blobfuse2.service"
echo "  查看日志: sudo journalctl -u blobfuse2.service -f"
echo ""
echo "手动挂载命令:"
echo "  sudo blobfuse2 mount /mnt/blobfuse2 --config-file=$ACTUAL_HOME/config.yaml"
echo ""
echo "手动卸载命令:"
echo "  sudo fusermount -u /mnt/blobfuse2"
echo ""
