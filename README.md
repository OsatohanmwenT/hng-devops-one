# Automated Docker Deployment Script

## Overview
This script automates the deployment of Dockerized applications to remote Linux servers.

## Features
- ✅ Automated repository cloning with authentication
- ✅ Remote server setup (Docker, Docker Compose, Nginx)
- ✅ Container deployment and health checking
- ✅ Nginx reverse proxy configuration
- ✅ Comprehensive logging and error handling
- ✅ Idempotent execution

## Prerequisites
- Bash shell (Linux/macOS/WSL)
- Git installed
- SSH access to remote server
- GitHub Personal Access Token

## Usage

1. Make script executable:
```bash
chmod +x deploy.sh
```

2. Run the script:
```bash
./deploy.sh
```

3. Provide required information when prompted:
   - Git repository URL
   - Personal Access Token
   - Branch name (defaults to main)
   - SSH username
   - Server IP address
   - SSH key path
   - Application port

## Deployment Process

The script performs the following steps:
1. Validates all user inputs
2. Clones/updates the Git repository
3. Verifies Docker configuration files
4. Establishes SSH connection to remote server
5. Installs required software (Docker, Nginx)
6. Transfers application files
7. Builds and runs Docker containers
8. Configures Nginx reverse proxy
9. Validates deployment success

## Testing

Deployed application: http://YOUR_SERVER_IP

Test endpoints:
- Main page: `http://YOUR_SERVER_IP/`
- Health check: `http://YOUR_SERVER_IP/health`

## Logs

Each deployment creates a timestamped log file:
```
deploy_YYYYMMDD_HHMMSS.log
```

## Cleanup

To remove deployed resources:
```bash
./deploy.sh --cleanup
```

## Author
Your Full Name

## Repository
https://github.com/YOUR_USERNAME/devops-deployment

## Demo Application
https://github.com/YOUR_USERNAME/YOUR_APP_REPO
