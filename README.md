# 🚀 Automated Docker Deployment Script

This Bash script automates **end-to-end deployment** of a Dockerized application to a remote Linux server (e.g., AWS EC2, GCP VM, or DigitalOcean Droplet).  
It handles everything — from validating inputs, preparing the server environment, deploying Docker containers, and configuring NGINX as a reverse proxy — all in one execution.

---

## 🧩 Features

✅ **Input validation** for:
- GitHub repository URL and branch name  
- GitHub Personal Access Token (PAT)  
- SSH key, server username, and IP address  
- Application port  

✅ **Automatic environment setup** on the remote server:
- Installs and verifies Docker, Docker Compose, and NGINX  
- Adds user to Docker group  
- Updates system packages  

✅ **Code deployment**:
- Clones your repository (with PAT authentication)  
- Syncs project files to remote server via `rsync`  
- Builds and runs Docker containers  
- Configures NGINX as reverse proxy  

✅ **Validation and error handling**:
- Checks running containers, Docker and NGINX services  
- Verifies external HTTP access  
- Logs all actions in a timestamped file  

✅ **Cleanup mode** *(optional)*:
- Removes containers, project files, and NGINX configs cleanly.

---

## 🧰 Prerequisites

Before running this script, ensure you have:

1. **A GitHub Repository** containing your Dockerfile or `docker-compose.yml`
2. **A valid GitHub Personal Access Token (PAT)** with `repo` access
3. **A remote Linux server (Ubuntu recommended)** with SSH access
4. **SSH private key (.pem or id_rsa)** with correct permissions (`chmod 600`)
5. **rsync** and **SSH** installed on your local machine

---

## ⚙️ Usage

### 1️⃣ Make the script executable

```bash
chmod +x deploy.sh
