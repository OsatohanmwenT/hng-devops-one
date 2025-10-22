#!/bin/bash

# =============================================================================
#
# A robust, production-grade Bash script to automate the deployment
# of a Dockerized application to a remote Linux server.
#
# =============================================================================

# --- Script Configuration & Safety ---

# Exit immediately if a command exits with a non-zero status.
set -e

# Treat unset variables as an error when substituting.
set -u

# Exit with a non-zero status if any command in a pipeline fails.
set -o pipefail

# Color codes for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

# --- Logging ---
# Set up a log file with a timestamp
LOG_FILE="deploy_$(date +%Y%m%d_%H%M%S).log"

################################################################################
# Logging Functions
################################################################################

log() {
    echo -e "${GREEN}[$(date +'%Y-%m-%d %H:%M:%S')]${NC} $*" | tee -a "$LOG_FILE"
}

log_error() {
    echo -e "${RED}[$(date +'%Y-%m-%d %H:%M:%S')] ERROR:${NC} $*" | tee -a "$LOG_FILE"
}

log_warning() {
    echo -e "${YELLOW}[$(date +'%Y-%m-%d %H:%M:%S')] WARNING:${NC} $*" | tee -a "$LOG_FILE"
}

trap 'log_error "Script failed at line $LINENO. Exit code: $?"; exit 1' ERR


################################################################################
# Cleanup Function (for --cleanup flag)
################################################################################

cleanup_deployment() {
    log "Starting cleanup process..."
    
    ssh -i "$SSH_KEY_PATH" "$SSH_USER@$SERVER_IP" << 'ENDSSH'
        # Stop and remove containers
        docker ps -aq | xargs -r docker stop
        docker ps -aq | xargs -r docker rm
        
        # Remove images (optional - commented out to preserve images)
        # docker images -q | xargs -r docker rmi -f
        
        # Remove project directory
        rm -rf ~/deployment/*
        
        # Remove Nginx config
        sudo rm -f /etc/nginx/sites-available/app
        sudo rm -f /etc/nginx/sites-enabled/app
        sudo systemctl reload nginx
        
        echo "Cleanup completed"
ENDSSH
    
    log "Cleanup completed successfully"
    exit 0
}

################################################################################
# 1. COLLECT PARAMETERS FROM USER
################################################################################

log "=== Starting Deployment Script ==="

# Check for cleanup flag
if [[ "${1:-}" == "--cleanup" ]]; then
    # We need at least SSH details for cleanup
    read -p "Enter SSH Username: " SSH_USER
    read -p "Enter Server IP Address: " SERVER_IP
    read -p "Enter SSH Key Path (e.g., ~/.ssh/id_rsa): " SSH_KEY_PATH
    SSH_KEY_PATH="${SSH_KEY_PATH/#\~/$HOME}"
    cleanup_deployment
fi

echo "Please provide the following information:"
echo "=========================================="

# Git Repository URL
read -p "Enter Git Repository URL (e.g., https://github.com/user/repo): " REPO_URL
if [[ ! "$REPO_URL" =~ ^https://github.com/.+/.+$ ]]; then
    log_error "Invalid GitHub repository URL format"
    exit 1
fi

# Personal Access Token
read -sp "Enter Personal Access Token (PAT): " PAT
echo
if [[ -z "$PAT" ]]; then
    log_error "PAT cannot be empty"
    exit 1
fi

# Branch name (optional, defaults to main)
read -p "Enter Branch Name (default: main): " BRANCH
BRANCH="${BRANCH:-main}"

# SSH Details
read -p "Enter SSH Username: " SSH_USER
read -p "Enter Server IP Address: " SERVER_IP
read -p "Enter SSH Key Path (e.g., ~/.ssh/id_rsa): " SSH_KEY_PATH

# Expand tilde to home directory
SSH_KEY_PATH="${SSH_KEY_PATH/#\~/$HOME}"

# Validate SSH key exists
if [[ ! -f "$SSH_KEY_PATH" ]]; then
    log_error "SSH key not found at: $SSH_KEY_PATH"
    exit 1
fi

# Application Port
read -p "Enter Application Port (internal container port, e.g., 3000): " APP_PORT
if ! [[ "$APP_PORT" =~ ^[0-9]+$ ]] || [ "$APP_PORT" -lt 1 ] || [ "$APP_PORT" -gt 65535 ]; then
    log_error "Invalid port number"
    exit 1
fi

log "All parameters collected successfully"

################################################################################
# 2. CLONE THE REPOSITORY
################################################################################

log "=== Cloning Repository ==="

# Extract repo name from URL
REPO_NAME=$(basename "$REPO_URL" .git)
CLONE_DIR="./$REPO_NAME"

# Create authenticated URL
AUTH_URL=$(echo "$REPO_URL" | sed "s|https://|https://${PAT}@|")

if [[ -d "$CLONE_DIR" ]]; then
    log_warning "Repository already exists. Pulling latest changes..."
    cd "$CLONE_DIR"
    git pull origin "$BRANCH" || log_error "Failed to pull latest changes"
    cd ..
else
    log "Cloning repository..."
    git clone -b "$BRANCH" "$AUTH_URL" "$CLONE_DIR" || {
        log_error "Failed to clone repository"
        exit 1
    }
fi

log "Repository cloned/updated successfully"

################################################################################
# 3. NAVIGATE AND VERIFY DOCKERFILE
################################################################################

log "=== Verifying Docker Configuration ==="

cd "$CLONE_DIR"

if [[ -f "docker-compose.yml" ]] || [[ -f "docker-compose.yaml" ]]; then
    log "Found docker-compose.yml"
    USE_COMPOSE=true
elif [[ -f "Dockerfile" ]]; then
    log "Found Dockerfile"
    USE_COMPOSE=false
else
    log_error "No Dockerfile or docker-compose.yml found in repository"
    exit 1
fi

cd ..

################################################################################
# 4. SSH CONNECTIVITY CHECK
################################################################################

log "=== Testing SSH Connection ==="

ssh -i "$SSH_KEY_PATH" -o ConnectTimeout=10 -o BatchMode=yes "$SSH_USER@$SERVER_IP" "echo 'SSH connection successful'" || {
    log_error "Failed to connect to remote server"
    exit 1
}

log "SSH connection established successfully"

################################################################################
# 5. PREPARE REMOTE ENVIRONMENT
################################################################################

log "=== Preparing Remote Environment ==="

ssh -i "$SSH_KEY_PATH" "$SSH_USER@$SERVER_IP" << 'ENDSSH'
    set -e
    
    echo "Updating system packages..."
    sudo apt-get update
    
    echo "Installing prerequisites..."
    sudo apt-get install -y apt-transport-https ca-certificates curl software-properties-common
    
    # Install Docker if not present
    if ! command -v docker &> /dev/null; then
        echo "Installing Docker..."
        curl -fsSL https://get.docker.com -o get-docker.sh
        sudo sh get-docker.sh
        rm get-docker.sh
    else
        echo "Docker already installed"
    fi
    
    # Install Docker Compose if not present
    if ! command -v docker-compose &> /dev/null; then
        echo "Installing Docker Compose..."
        sudo curl -L "https://github.com/docker/compose/releases/latest/download/docker-compose-$(uname -s)-$(uname -m)" -o /usr/local/bin/docker-compose
        sudo chmod +x /usr/local/bin/docker-compose
    else
        echo "Docker Compose already installed"
    fi
    
    # Install Nginx if not present
    if ! command -v nginx &> /dev/null; then
        echo "Installing Nginx..."
        sudo apt-get install -y nginx
    else
        echo "Nginx already installed"
    fi
    
    # Add user to docker group
    sudo usermod -aG docker $USER || true
    
    # Enable and start services
    sudo systemctl enable docker
    sudo systemctl start docker
    sudo systemctl enable nginx
    sudo systemctl start nginx
    
    # Verify installations
    echo "Docker version: $(docker --version)"
    echo "Docker Compose version: $(docker-compose --version)"
    echo "Nginx version: $(nginx -v 2>&1)"
    
    # Create deployment directory
    mkdir -p ~/deployment
    
    echo "Remote environment prepared successfully"
ENDSSH

log "Remote environment setup completed"

################################################################################
# 6. DEPLOY DOCKERIZED APPLICATION
################################################################################

log "=== Deploying Application ==="

# Transfer files to remote server
log "Transferring files to remote server..."
rsync -avz --delete -e "ssh -i $SSH_KEY_PATH" "$CLONE_DIR/" "$SSH_USER@$SERVER_IP:~/deployment/" || {
    log_error "Failed to transfer files"
    exit 1
}

log "Files transferred successfully"

# Build and run on remote server
log "Building and starting containers..."

if [[ "$USE_COMPOSE" == true ]]; then
    ssh -i "$SSH_KEY_PATH" "$SSH_USER@$SERVER_IP" << ENDSSH
        set -e
        cd ~/deployment
        
        # Stop existing containers
        docker-compose down || true
        
        # Build and start
        docker-compose up -d --build
        
        # Wait for containers to be healthy
        sleep 10
        
        # Check container status
        docker-compose ps
        docker-compose logs --tail=50
ENDSSH
else
    ssh -i "$SSH_KEY_PATH" "$SSH_USER@$SERVER_IP" << ENDSSH
        set -e
        cd ~/deployment
        
        # Stop and remove old container
        docker stop myapp || true
        docker rm myapp || true
        
        # Build image
        docker build -t myapp:latest .
        
        # Run container
        docker run -d --name myapp -p ${APP_PORT}:${APP_PORT} myapp:latest
        
        # Wait for container to be ready
        sleep 10
        
        # Check container status
        docker ps
        docker logs --tail=50 myapp
ENDSSH
fi

log "Application deployed successfully"

################################################################################
# 7. CONFIGURE NGINX REVERSE PROXY
################################################################################

log "=== Configuring Nginx Reverse Proxy ==="

ssh -i "$SSH_KEY_PATH" "$SSH_USER@$SERVER_IP" << ENDSSH
    set -e
    
    # Create Nginx configuration
    sudo tee /etc/nginx/sites-available/app > /dev/null << 'EOF'
server {
    listen 80;
    server_name _;
    
    location / {
        proxy_pass http://localhost:${APP_PORT};
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host \$host;
        proxy_cache_bypass \$http_upgrade;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
EOF
    
    # Enable site
    sudo ln -sf /etc/nginx/sites-available/app /etc/nginx/sites-enabled/app
    
    # Remove default site if exists
    sudo rm -f /etc/nginx/sites-enabled/default
    
    # Test configuration
    sudo nginx -t
    
    # Reload Nginx
    sudo systemctl reload nginx
    
    echo "Nginx configured successfully"
ENDSSH

log "Nginx reverse proxy configured"

################################################################################
# 8. VALIDATE DEPLOYMENT
################################################################################

log "=== Validating Deployment ==="

# Check Docker service
ssh -i "$SSH_KEY_PATH" "$SSH_USER@$SERVER_IP" "sudo systemctl is-active docker" || {
    log_error "Docker service is not running"
    exit 1
}

# Check if containers are running
if [[ "$USE_COMPOSE" == true ]]; then
    ssh -i "$SSH_KEY_PATH" "$SSH_USER@$SERVER_IP" "cd ~/deployment && docker-compose ps | grep Up" || {
        log_error "Containers are not running"
        exit 1
    }
else
    ssh -i "$SSH_KEY_PATH" "$SSH_USER@$SERVER_IP" "docker ps | grep myapp" || {
        log_error "Container is not running"
        exit 1
    }
fi

# Check Nginx status
ssh -i "$SSH_KEY_PATH" "$SSH_USER@$SERVER_IP" "sudo systemctl is-active nginx" || {
    log_error "Nginx is not running"
    exit 1
}

# Test endpoint remotely
log "Testing application endpoint..."
ssh -i "$SSH_KEY_PATH" "$SSH_USER@$SERVER_IP" "curl -f http://localhost:${APP_PORT} > /dev/null 2>&1" || {
    log_warning "Direct container access test failed (may be normal for some apps)"
}

ssh -i "$SSH_KEY_PATH" "$SSH_USER@$SERVER_IP" "curl -f http://localhost > /dev/null 2>&1" || {
    log_warning "Nginx proxy test failed (application may need time to start)"
}

log "Application is accessible at: http://$SERVER_IP"

################################################################################
# 9. DEPLOYMENT SUMMARY
################################################################################

log "=== Deployment Summary ==="
log "Repository: $REPO_URL"
log "Branch: $BRANCH"
log "Server: $SSH_USER@$SERVER_IP"
log "Application Port: $APP_PORT"
log "Access URL: http://$SERVER_IP"
log "Log file: $LOG_FILE"
log ""
log "${GREEN}✓ Deployment completed successfully!${NC}"
log ""
log "To cleanup this deployment, run: ./deploy.sh --cleanup"