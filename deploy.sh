#!/bin/bash

# === Logging Setup ===
LOG_FILE="deploy_$(date +%Y%m%d_%H%M%S).log"
exec > >(tee -a "$LOG_FILE") 2>&1

echo "📜 Logging started: $LOG_FILE"
echo "=============================================="



# === Error Handling ===
trap 'handle_error $? $LINENO' ERR

handle_error() {
    local exit_code=$1
    local line_no=$2
    echo "❌ Error occurred on line $line_no. Exit code: $exit_code"
    echo "🧾 Check log file: $LOG_FILE for more details."
    exit $exit_code
}

# Ensure script fails fast on error
set -euo pipefail





read -p "Enter your Git Repository URL: " REPO_URL

if [[ "$REPO_URL" =~ ^https://github\.com/[a-zA-Z0-9._-]+/[a-zA-Z0-9._-]+(\.git)?$ ]]; then
    echo "✅ Valid GitHub URL format."
else
    echo "❌ Invalid GitHub repository URL format."
    exit 1
fi


read -p "Enter your Personal Access Token (PAT): " PAT_TOKEN

if [[ ! "$PAT_TOKEN" =~ ^github_pat_[A-Za-z0-9_]+$ ]]; then
    echo "❌ Invalid PAT format. It should start with 'github_pat_' and contain only letters, numbers, or underscores."
    exit 1
else
    echo "✅ PAT format looks valid."
fi

read -p "Enter the branch to deploy (default is 'main'): " BRANCH_NAME
BRANCH_NAME=${BRANCH_NAME:-main}

if [[ ! "$BRANCH_NAME" =~ ^[A-Za-z0-9._/-]+$ ]]; then
    echo "❌ Invalid branch name. Only letters, numbers, dots, underscores, hyphens, and slashes are allowed."
    exit 1
fi
echo "✅ Branch name format looks good: $BRANCH_NAME"


echo "********** Remote Server Details **********"

read -p "Enter the remote server IP address: " SERVER_IP

# Validate IPv4 format
if [[ ! $SERVER_IP =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ]]; then
    echo "❌ Invalid IP address format."
    exit 1
fi

# Check that each octet is within 0–255
IFS='.' read -r -a octets <<< "$SERVER_IP"
for octet in "${octets[@]}"; do
    if ((octet < 0 || octet > 255)); then
        echo "❌ Invalid IP address: each octet must be between 0 and 255."
        exit 1
    fi
done
echo "✅ Valid IP address: $SERVER_IP"

read -p "Enter the remote server username: " SERVER_USER
# Check if empty
if [ -z "$SERVER_USER" ]; then
    echo "❌ Username cannot be empty."
    exit 1
fi
# Check for invalid characters (only allow letters, numbers, underscores, hyphens)
if ! [[ "$SERVER_USER" =~ ^[a-zA-Z0-9_-]+$ ]]; then
    echo "❌ Invalid username. Only letters, numbers, underscores, and hyphens are allowed."
    exit 1
fi
echo "✅ Username accepted: $SERVER_USER"


read -p "Enter the SSH key path (default is '~/.ssh/id_rsa'): " SSH_KEY_PATH
SSH_KEY_PATH=${SSH_KEY_PATH:-~/.ssh/id_rsa}

# Expand ~ to full home directory path
SSH_KEY_PATH="${SSH_KEY_PATH/#\~/$HOME}"
# Check if file exists
if [ ! -f "$SSH_KEY_PATH" ]; then
    echo "❌ SSH key file not found at: $SSH_KEY_PATH"
    exit 1
fi
# Check file permissions (should be 600 or stricter)
PERMS=$(stat -c "%a" "$SSH_KEY_PATH")
if [ "$PERMS" -gt 600 ]; then
    echo "⚠️  Warning: SSH key file permissions too open ($PERMS)."
    echo "👉 Run: chmod 600 \"$SSH_KEY_PATH\""
    exit 1
fi
# Check that it looks like a private key
if ! grep -q "PRIVATE KEY" "$SSH_KEY_PATH"; then
    echo "❌ The specified file does not appear to be a valid private key."
    echo "👉 Ensure you provided the correct private key (not a .pub file)."
    exit 1
fi
# Test if the key can be read by SSH
if ! ssh-keygen -y -f "$SSH_KEY_PATH" >/dev/null 2>&1; then
    echo "❌ Invalid SSH key — unable to read or parse the key file."
    echo "👉 It may be corrupted or password-protected."
    exit 1
fi
echo "✅ SSH key file validated and usable: $SSH_KEY_PATH"



read -p "Enter the Application port (internal container port) (default is '80'): " APP_PORT
APP_PORT=${APP_PORT:-80}

# Check if it's a number
if ! [[ "$APP_PORT" =~ ^[0-9]+$ ]]; then
    echo "❌ Invalid port. Must be a numeric value."
    exit 1
fi
# --- Check valid port range ---
if [ "$APP_PORT" -lt 1 ] || [ "$APP_PORT" -gt 65535 ]; then
    echo "❌ Invalid port number. Must be between 1 and 65535."
    exit 1
fi
echo "✅ Application port set to: $APP_PORT"

echo "**********Cloning repository from $REPO_URL ...**********"



# --- Extract repo name from URL (for directory navigation) ---
REPO_NAME=$(basename -s .git "$REPO_URL")

echo "🚀 Preparing to clone or update repository: $REPO_NAME"

# --- ✅ Clone or pull latest changes ---
if [ -d "$REPO_NAME/.git" ]; then
    echo "📁 Repository already exists. Pulling latest changes..."
    cd "$REPO_NAME" || { echo "❌ Failed to enter repo directory."; exit 1; }
    git pull origin "$BRANCH_NAME" || { echo "❌ Git pull failed."; exit 1; }
else
    echo "🌀 Cloning repository..."
    # Insert token for authentication
    AUTH_URL=$(echo "$REPO_URL" | sed "s#https://#https://$PAT_TOKEN@#")
    git clone -b "$BRANCH_NAME" "$AUTH_URL" || { echo "❌ Git clone failed."; exit 1; }
    cd "$REPO_NAME" || { echo "❌ Failed to enter cloned repo."; exit 1; }
fi

# --- ✅ Verify branch ---
CURRENT_BRANCH=$(git rev-parse --abbrev-ref HEAD)
if [ "$CURRENT_BRANCH" != "$BRANCH_NAME" ]; then
    echo "🔀 Switching to branch: $BRANCH_NAME"
    git checkout "$BRANCH_NAME" || { echo "❌ Failed to switch branch."; exit 1; }
fi

echo "✅ Repository ready on branch: $BRANCH_NAME"

# --- Verify Project Files ---
echo "🔍 Checking for Docker configuration files..."
if [ -f "docker-compose.yml" ]; then
    echo "✅ Found docker-compose.yml"
elif [ -f "Dockerfile" ]; then
    echo "✅ Found Dockerfile"
else
    echo "❌ No Dockerfile or docker-compose.yml found in project directory!"
    exit 1
fi

echo "📂 Current directory: $(pwd)"
echo "✅ Repository successfully cloned and verified."





echo "🔍 Testing connectivity to $SERVER_IP..."

# Check ping connectivity (optional but useful)
ping -c 2 -W 3 "$SERVER_IP" >/dev/null 2>&1
if [ $? -ne 0 ]; then
    echo "❌ Unable to reach $SERVER_IP via ping. Check network or IP."
    exit 1
fi

# Dry-run SSH test
ssh -i "$SSH_KEY_PATH" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes -o ConnectTimeout=5 "$SERVER_USER@$SERVER_IP" "echo 'SSH connection OK'" >/dev/null 2>&1
if [ $? -ne 0 ]; then
    echo "❌ SSH connection failed! Verify username, IP, or key access."
    exit 1
fi
echo "✅ SSH connection verified to $SERVER_USER@$SERVER_IP"









# --- Prepare Remote Environment ---
echo "⚙️  Preparing remote environment on $SERVER_IP..."

ssh -i "$SSH_KEY_PATH" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "$SERVER_USER@$SERVER_IP" bash <<'REMOTE_CMDS'
    set -e  # exit on first error

    echo "🚀 Updating system packages..."
    sudo apt-get update -y && sudo apt-get upgrade -y



    echo "🐳 Checking for Docker installation..."
    if ! command -v docker >/dev/null 2>&1; then
        echo "🛠 Installing Docker..."
        curl -fsSL https://get.docker.com | sudo bash
        sudo systemctl enable docker
        sudo systemctl start docker
    else
        echo "✅ Docker already installed."
    fi

    echo "🔧 Checking for Docker Compose..."
    if ! command -v docker-compose >/dev/null 2>&1; then
        echo "🧩 Installing Docker Compose..."
        sudo curl -L "https://github.com/docker/compose/releases/latest/download/docker-compose-$(uname -s)-$(uname -m)" -o /usr/local/bin/docker-compose
        sudo chmod +x /usr/local/bin/docker-compose
    else
        echo "✅ Docker Compose already installed."
    fi

    echo "🌐 Checking for Nginx..."
    if ! command -v nginx >/dev/null 2>&1; then
        echo "🌍 Installing Nginx..."
        sudo apt install nginx -y
        sudo systemctl enable nginx
        sudo systemctl start nginx
    else
        echo "✅ Nginx already installed."
    fi

    echo "👥 Ensuring current user is in Docker group..."
    if ! groups "$USER" | grep -q '\bdocker\b'; then
        sudo usermod -aG docker "$USER"
        echo "✅ Added $USER to Docker group (relogin may be required)."
    else
        echo "✅ User $USER is already in Docker group."
    fi

    echo "🔍 Verifying installation versions..."
    docker --version
    docker-compose --version
    nginx -version

    echo "✅ Remote environment setup complete!"
REMOTE_CMDS

if [ $? -eq 0 ]; then
    echo "🎯 Environment successfully configured on $SERVER_IP"
else
    echo "❌ Failed to configure environment. Check logs for errors."
    exit 1
fi




# Automatically derive project name from the repo URL
PROJECT_NAME=$(basename -s .git "$REPO_URL")

# === Step 6: Deploy Dockerized Application ===
echo "🚀 Deploying Dockerized application to $SERVER_IP..."

echo "🧹 Cleaning up old project directory on remote server..."

ssh -i "$SSH_KEY_PATH" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "$SERVER_USER@$SERVER_IP" <<REMOTE_CLEANUP
    set -e
    if [ -d "/home/$SERVER_USER/$PROJECT_NAME" ]; then
        echo "⚠️  Removing existing project folder..."
        rm -rf "/home/$SERVER_USER/$PROJECT_NAME"
    else
        echo "✅ No existing project folder found."
    fi
REMOTE_CLEANUP


echo "📦 Syncing project files to remote server using rsync..."

rsync -avz \
    -e "ssh -i $SSH_KEY_PATH -o StrictHostKeyChecking=no -o IdentitiesOnly=yes -o UserKnownHostsFile=/dev/null" \
    --rsync-path="sudo rsync" \
    --exclude '.git' \
    --exclude '.env' \
    --exclude 'node_modules' \
    ./ "$SERVER_USER@$SERVER_IP:/home/$SERVER_USER/$PROJECT_NAME/"


if [ $? -ne 0 ]; then
    echo "❌ Failed to transfer project files via rsync."
    exit 1
else
    echo "✅ Project files successfully synced to remote server."
fi


# --- Build and Run Containers on Remote Server ---
echo "🚀 Starting remote deployment..."

ssh -i "$SSH_KEY_PATH" \
    -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/dev/null \
    "$SERVER_USER@$SERVER_IP" \
    "PROJECT_NAME='$PROJECT_NAME' APP_PORT='$APP_PORT' SERVER_USER='$SERVER_USER' bash -s" <<'REMOTE_CMDS'

set -e

echo "📂 Navigating to project directory..."
cd /home/$SERVER_USER/$PROJECT_NAME || { echo "❌ Project directory not found."; exit 1; }

echo "🐳 Checking for Dockerfile or docker-compose.yml..."
echo "🔧 Project: $PROJECT_NAME"
echo "🧩 App Port: $APP_PORT"

if [ -f docker-compose.yml ]; then
    echo "📦 Using docker-compose for deployment..."
    sudo docker-compose down || true
    sudo docker-compose build
    sudo docker-compose up -d

elif [ -f Dockerfile ]; then
    echo "📦 Using Dockerfile for deployment..."
    CONTAINER_NAME="${PROJECT_NAME}_container"
    sudo docker stop "${CONTAINER_NAME}" >/dev/null 2>&1 || true
    sudo docker rm "${CONTAINER_NAME}" >/dev/null 2>&1 || true

    echo "🛠️  Building Docker image: $PROJECT_NAME"
    sudo docker build -t "$PROJECT_NAME" .

    echo "🚀 Running new container: ${CONTAINER_NAME}"
    sudo docker run -d --name "${CONTAINER_NAME}" -p ${APP_PORT}:${APP_PORT} "$PROJECT_NAME"

else
    echo "❌ No Dockerfile or docker-compose.yml found!"
    exit 1
fi

echo "🔍 Checking container status..."
sudo docker ps --filter "name=${PROJECT_NAME}" --format "table {{.Names}}\t{{.Status}}\t{{.Ports}}"

echo "📜 Checking container logs (last 5 lines)..."
CONTAINER_ID=$(sudo docker ps --filter "name=${PROJECT_NAME}" -q | head -n 1)
if [ -n "$CONTAINER_ID" ]; then
    sudo docker logs --tail 5 "$CONTAINER_ID"
else
    echo "⚠️  No running container found for ${PROJECT_NAME}"
fi


REMOTE_CMDS



echo "✅ Application deployed successfully."


# === Configure NGINX Reverse Proxy ===
echo "🌐 Configuring NGINX as reverse proxy..."

ssh -i "$SSH_KEY_PATH" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    "$SERVER_USER@$SERVER_IP" \
    "PROJECT_NAME='$PROJECT_NAME' SERVER_USER='$SERVER_USER' SERVER_IP='$SERVER_IP' SSH_KEY_PATH='$SSH_KEY_PATH' APP_PORT='$APP_PORT' bash -s"<<'REMOTE_CMDS'

set -e

if [[ "${1:-}" == "--cleanup" ]]; then
    echo "🧹 Cleanup mode activated — removing deployed resources..."

    ssh -i "$SSH_KEY_PATH" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
        "$SERVER_USER@$SERVER_IP" bash -s <<CLEANUP_CMDS
set -e
echo "🛑 Stopping and removing Docker containers..."
sudo docker ps -q | xargs -r sudo docker stop
sudo docker container prune -f

echo "🧼 Removing NGINX config..."
sudo rm -f /etc/nginx/sites-available/${PROJECT_NAME}.conf /etc/nginx/sites-enabled/${PROJECT_NAME}.conf
sudo systemctl reload nginx || true

echo "🧹 Deleting project directory..."
sudo rm -rf /home/${SERVER_USER}/${PROJECT_NAME}

echo "✅ Cleanup complete."
CLEANUP_CMDS

    exit 0
fi

# --- NGINX SETUP SECTION ---
NGINX_CONF="/etc/nginx/sites-available/${PROJECT_NAME}.conf"
NGINX_LINK="/etc/nginx/sites-enabled/${PROJECT_NAME}.conf"

echo "📝 Creating NGINX configuration for ${PROJECT_NAME}..."

sudo bash -c "cat > ${NGINX_CONF}" <<NGINX_EOF
server {
    listen 80;
    server_name ${SERVER_IP};

    location / {
        proxy_pass http://127.0.0.1:${APP_PORT};
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
}
NGINX_EOF

echo "🔗 Enabling NGINX site..."
sudo ln -sf "${NGINX_CONF}" "${NGINX_LINK}"

echo "🧪 Testing NGINX configuration..."
sudo nginx -t

echo "🔁 Reloading NGINX..."
sudo systemctl reload nginx
REMOTE_CMDS


echo "✅ NGINX reverse proxy configured successfully."


# === Step 8: Validate Deployment ===
echo "🔎 Validating deployment accessibility..."

# Check Docker service
ssh -i "$SSH_KEY_PATH" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "$SERVER_USER@$SERVER_IP" "sudo systemctl is-active --quiet docker"
if [ $? -ne 0 ]; then
    echo "❌ Docker service is not running on remote server."
    exit 1
fi
echo "✅ Docker service is active."

# Check container is running
ssh -i "$SSH_KEY_PATH" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "$SERVER_USER@$SERVER_IP" "sudo docker ps --filter 'name=${PROJECT_NAME}' --format '{{.Names}}' | grep -q ${PROJECT_NAME}"
if [ $? -ne 0 ]; then
    echo "❌ Container for ${PROJECT_NAME} is not running."
    exit 1
fi
echo "✅ Application container is running."

# Check NGINX service
ssh -i "$SSH_KEY_PATH" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "$SERVER_USER@$SERVER_IP" "sudo systemctl is-active --quiet nginx"
if [ $? -ne 0 ]; then
    echo "❌ NGINX service not running."
    exit 1
fi
echo "✅ NGINX service is running."

# Validate endpoint locally and externally
RESPONSE=$(ssh -i "$SSH_KEY_PATH" -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null "$SERVER_USER@$SERVER_IP" "curl -s -o /dev/null -w '%{http_code}' http://localhost")
if [ "$RESPONSE" -eq 200 ]; then
    echo "🌍 Local NGINX proxy test successful (HTTP 200 OK)."
else
    echo "⚠️ Local proxy test returned HTTP $RESPONSE"
fi

EXT_RESPONSE=$(curl -s -o /dev/null -w '%{http_code}' "http://${SERVER_IP}")
if [ "$EXT_RESPONSE" -eq 200 ]; then
    echo "✅ External access verified: http://${SERVER_IP}"
else
    echo "❌ External access failed (HTTP $EXT_RESPONSE). Check firewall or NGINX proxy."
    exit 1
fi

echo "🎯 Deployment validation completed successfully!"



echo "=============================================="
echo "🎉 Deployment completed successfully!"
echo "📜 Log file saved as: $LOG_FILE"
echo "✅ All systems operational."
echo "=============================================="
