# Mojaloop IIPS Production-Aligned Setup & POC Deployment Guide

A comprehensive, step-by-step deployment guide to set up a fully functioning **Mojaloop Interoperable Instant Payment System (IIPS)** environment and **Interactive Mobile Simulator** from scratch on a clean **AWS EC2 (Ubuntu Linux)** instance.

---

## 1. Prerequisites & AWS Infrastructure Sizing

### 1.1 Recommended EC2 Instance Sizing
* **Instance Type:** `t3.large` (Minimum: 2 vCPU, 8 GB RAM) or `t3.xlarge` (Recommended: 4 vCPU, 16 GB RAM)
* **Operating System:** Ubuntu 22.04 LTS or Ubuntu 24.04 LTS (x86_64)
* **Storage (EBS Volume):** Minimum **40 GB - 50 GB (gp3)** with default IOPS

### 1.2 AWS Security Group Inbound Rules
Ensure the following ports are open in your AWS EC2 Security Group:

| Port | Protocol | Source | Description |
| :--- | :--- | :--- | :--- |
| **22** | TCP | `0.0.0.0/0` (or Admin IP) | SSH Remote Administration |
| **80** | TCP | `0.0.0.0/0` | HTTP Web Access (Nginx Reverse Proxy) |
| **9660** | TCP | `0.0.0.0/0` | Direct TTK UI & Mobile Simulator Access |
| **443** | TCP | `0.0.0.0/0` | HTTPS Access (Optional with SSL) |

---

## 2. Server Initialization & Virtual Memory (Swap) Setup

Running all 28 Mojaloop microservices simultaneously requires sufficient virtual memory. Without Swap, services like `objstore` (MongoDB), `mysql`, or `kafka` may be terminated by the Linux OOM (Out Of Memory) Killer.

Log into your new EC2 instance via SSH and run:

```bash
# 1. Update system package index
sudo apt-get update && sudo apt-get upgrade -y

# 2. Allocate a 4 GB Swap file to avoid OOM crashes
sudo fallocate -l 4G /swapfile
sudo chmod 600 /swapfile
sudo mkswap /swapfile
sudo swapon /swapfile
echo '/swapfile none swap sw 0 0' | sudo tee -a /etc/fstab

# 3. Increase Linux kernel virtual memory map limit (Required by Kafka / Datastores)
sudo sysctl -w vm.max_map_count=262144
echo 'vm.max_map_count=262144' | sudo tee -a /etc/sysctl.conf
```

---

## 3. Install Docker Engine & Docker Compose v2

```bash
# 1. Install prerequisites
sudo apt-get install -y ca-certificates curl gnupg lsb-release git jq python3 python3-pip

# 2. Add Docker official GPG key
sudo install -m 0755 -d /etc/apt/keyrings
curl -fsSL https://download.docker.com/linux/ubuntu/gpg | sudo gpg --dearmor -o /etc/apt/keyrings/docker.gpg
sudo chmod a+r /etc/apt/keyrings/docker.gpg

# 3. Set up the Docker repository
echo \
  "deb [arch="$(dpkg --print-architecture)" signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu \
  "$(. /etc/os-release && echo "$VERSION_CODENAME")" stable" | \
  sudo tee /etc/apt/sources.list.d/docker.list > /dev/null

# 4. Install Docker Engine, CLI, Containerd, and Docker Compose Plugin
sudo apt-get update
sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

# 5. Create compatibility symlink for standalone docker-compose
sudo ln -sf /usr/libexec/docker/cli-plugins/docker-compose /usr/local/bin/docker-compose

# 6. Allow the non-root user (ubuntu) to run Docker
sudo usermod -aG docker $USER
newgrp docker
```

---

## 4. Clone Mojaloop Core Test Harness & Configure Public IP

```bash
cd /home/ubuntu
git clone https://github.com/mojaloop/ml-core-test-harness.git
cd /home/ubuntu/ml-core-test-harness

# Ensure complete read/write permissions for docker volumes and scripts
sudo chmod -R 777 ./docker
```

### 4.1 Set Public IP in `docker-compose.yml` (CRITICAL STEP)
By default, the `mojaloop-testing-toolkit-ui` service is configured with `localhost`. When accessing the web UI remotely from your personal browser, the frontend bundle must know your VM's public IP to communicate with the backend Testing Toolkit API (Port `9550`).

Run this command to automatically fetch your EC2 public IP and inject it into `docker-compose.yml` **before** launching containers:

```bash
# Automatically fetch VM Public IP and update API_BASE_URL
PUBLIC_IP=$(curl -s https://checkip.amazonaws.com | tr -d '[:space:]')
sed -i "s|API_BASE_URL=.*|API_BASE_URL=http://${PUBLIC_IP}:9550|g" docker-compose.yml

# Verify the setting
grep -n "API_BASE_URL" docker-compose.yml
```
*(Alternatively, you can manually open `docker-compose.yml` with `nano` and set `API_BASE_URL=http://<YOUR_EC2_PUBLIC_IP>:9550` under `mojaloop-testing-toolkit-ui`)*

---

### 4.2 Disable ALS Proxy Cache Fix
In a single-hub deployment, the Account Lookup Service (ALS) inter-scheme proxy cache causes false timeouts and attempts to send `/parties/{Type}/{ID}/error` callbacks because it misidentifies local discovery requests without destination headers as cross-scheme proxy requests.

Disable it using this command:

```bash
sed -i 's/"enabled": true/"enabled": false/' docker/config-modifier/configs/account-lookup-service.js
```

---

## 5. Launch All Mojaloop Core Services

Start all 28 core microservices and backing datastores in detached background mode:

```bash
cd /home/ubuntu/ml-core-test-harness
docker compose --profile all-services up -d
```

> **Note:** The stack requires **2 to 3 minutes** on first launch to perform MySQL schema migrations, Kafka topic initialization, and service health checks.

### Verify Service Health
Check the container health status:
```bash
docker ps --format 'table {{.Names}}\t{{.Status}}'
```
Confirm that `central-ledger`, `account-lookup-service`, `ml-api-adapter`, `quoting-service`, `kafka`, and `mojaloop-testing-toolkit` report `Up (healthy)`.

---

## 6. Run Hub Provisioning & Seed Test Suite

Run the automated Mojaloop Testing Toolkit (TTK) provisioning suite. Because `API_BASE_URL` was configured before startup, this step fully provisions ledger currencies (`XXX`, `XTS`), participant DFSPs (`pinkbankfsp`, `greenbankfsp`), accounts, rules, and MSISDN Oracle entries:

```bash
docker compose run --rm ttk-provisioning
```
Expected output: **100 / 100 Passed (100.00%)**.

---

## 7. Access & Demonstrate the POC

Everything is now fully operational! No manual database injection or extra custom scripts are required.

Open your browser and navigate to:
* **Mobile Simulator:** `http://<EC2-PUBLIC-IP>:9660/mobilesimulator`
* **Test Reports Dashboard:** `http://<EC2-PUBLIC-IP>:9660/admin/reports`

---

## 8. Configure Nginx Reverse Proxy (Port 80 Access)

Configure Nginx on the host to provide clean, universal web access over standard Port 80 (HTTP) while properly forwarding backend API requests and real-time WebSockets (`/socket.io/`):

```bash
sudo bash -c 'cat << "EOF" > /etc/nginx/sites-available/default
server {
    listen 80 default_server;
    listen [::]:80 default_server;

    server_name _;

    location / {
        proxy_pass http://127.0.0.1:9660;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host $host;
        proxy_cache_bypass $http_upgrade;
    }

    location /api/ {
        proxy_pass http://127.0.0.1:9550/api/;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host $host;
    }

    location /socket.io/ {
        proxy_pass http://127.0.0.1:9550/socket.io/;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host $host;
    }
}
EOF'

# Validate and reload Nginx
sudo nginx -t && sudo systemctl restart nginx
```

---

## 9. Enable Auto-Start on System Boot (`systemd`)

Ensure the entire Mojaloop container stack automatically starts if the EC2 instance is rebooted or stopped/started:

```bash
sudo bash -c 'cat << "EOF" > /etc/systemd/system/mojaloop.service
[Unit]
Description=Mojaloop Core Test Harness Stack
After=docker.service
Requires=docker.service

[Service]
Type=oneshot
RemainAfterExit=yes
WorkingDirectory=/home/ubuntu/ml-core-test-harness
ExecStart=/usr/local/bin/docker-compose --profile all-services up -d
ExecStop=/usr/local/bin/docker-compose --profile all-services stop

[Install]
WantedBy=multi-user.target
EOF'

# Reload systemd and enable service
sudo systemctl daemon-reload
sudo systemctl enable mojaloop.service
```

---

## 10. Live Verification & Meeting Demonstration

### 10.1 Web Interfaces
Access either of the live URLs in your browser using your EC2 Public IP:

* **Mobile Simulator (Standard Port 80):** `http://<EC2-PUBLIC-IP>/mobilesimulator`
* **Mobile Simulator (Direct Port 9660):** `http://<EC2-PUBLIC-IP>:9660/mobilesimulator`
* **Test Reports Dashboard:** `http://<EC2-PUBLIC-IP>:9660/admin/reports`

---

### 10.2 Demonstration Steps for the POC Meeting

```mermaid
sequenceDiagram
    autonumber
    actor Payer as Pink Bank App (Payer)
    participant Switch as Mojaloop Hub (Switch)
    actor Payee as Green Bank App (Payee)

    Note over Payer, Payee: Phase 1: Discovery (Lookup Party)
    Payer->>Switch: GET /parties/MSISDN/987654320
    Switch-->>Payer: 202 Accepted
    Switch->>Payee: Lookup account info
    Payee-->>Switch: PUT /parties (Justin Pierre)
    Switch->>Payer: Display payee name: Justin Pierre

    Note over Payer, Payee: Phase 2: Agreement (Quoting & Cryptographic Terms)
    Payer->>Switch: POST /quotes (Amount: 50)
    Switch->>Payee: Request fee & ILP Condition
    Payee-->>Switch: PUT /quotes (Fee: 0, ILP Packet)
    Switch->>Payer: Confirm Quote & Fee

    Note over Payer, Payee: Phase 3: Transfer (2-Phase Commit Execution)
    Payer->>Switch: POST /transfers (Reserve Funds)
    Switch->>Switch: Hold / Reserve Payer Funds
    Switch->>Payee: Send Fulfilment Request
    Payee-->>Switch: PUT /transfers (Transfer Fulfilled)
    Switch->>Switch: Commit Transfer to Ledger
    Switch-->>Payer: Transfer Successful (COMMITTED)
```

1. **Phase 1: Discovery (Party Lookup)**
   * On the **Pink Bank (Payer)** screen, enter Receiver Phone Number: `987654320`.
   * Click **Search** / **Next**.
   * Highlight: *"The switch calls Account Lookup Service and MSISDN Oracle to automatically resolve the recipient: **Justin Pierre (Green Bank)**."*
2. **Phase 2: Agreement (Quote Calculation)**
   * Enter Transfer Amount: `50` (or `100`).
   * Click **Get Quote**.
   * Highlight: *"The Quoting Service calculates inter-bank interchange fees and generates a cryptographic Interledger Protocol (ILP) condition packet."*
3. **Phase 3: Transfer (2-Phase Commit Execution)**
   * Click **Send Money**.
   * Highlight: *"The Central Ledger reserves the payer's liquidity, receives cryptographic fulfillment from Green Bank, and executes a 2-phase commit to permanently mark the transfer as **COMMITTED**."*
   * Observe the green checkmark and the animated real-time sequence diagram tracing all asynchronous HTTP requests and callbacks.

---

## 11. Troubleshooting & Useful Commands Cheatsheet

```bash
# View real-time logs of the Central Ledger
docker logs -f central-ledger

# View real-time logs of the Account Lookup Service
docker logs -f account-lookup-service

# View real-time logs of the Testing Toolkit engine
docker logs -f mojaloop-testing-toolkit

# Check registered participants in Central Ledger MySQL database
docker exec mysql mysql -ucentral_ledger -ppassword central_ledger -e "SELECT participantId, name, isActive FROM participant;"

# Check registered phone numbers in ALS Oracle MySQL database
docker exec mysql-als mysql -uoracle_msisdn -ppassword oracle_msisdn -e "SELECT * FROM oracleMSISDN;"

# Restart all services cleanly
docker compose --profile all-services restart
```
