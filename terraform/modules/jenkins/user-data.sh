#!/bin/bash
# S4-M01: install Jenkins and the CI tools on Amazon Linux 2023 (runs once, as root).
set -euxo pipefail
exec > /var/log/user-data.log 2>&1

# 1. Swap file: a t3.small has only 2 GB of RAM and a Java build can run out of memory
fallocate -l 2G /swapfile
chmod 600 /swapfile
mkswap /swapfile
swapon /swapfile
echo '/swapfile none swap sw 0 0' >> /etc/fstab

# 2. Base tools
dnf install -y git docker fontconfig java-21-amazon-corretto
systemctl enable --now docker

# 3. AWS CLI v2 (normally already present on Amazon Linux 2023)
command -v aws >/dev/null || dnf install -y awscli-2

# 4. kubectl
KUBECTL_VERSION="$(curl -sL https://dl.k8s.io/release/stable.txt)"
curl -sL -o /usr/local/bin/kubectl "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl"
chmod +x /usr/local/bin/kubectl

# 5. Trivy
cat > /etc/yum.repos.d/trivy.repo << 'REPO'
[trivy]
name=Trivy repository
baseurl=https://aquasecurity.github.io/trivy-repo/rpm/releases/$basearch/
gpgcheck=1
enabled=1
gpgkey=https://aquasecurity.github.io/trivy-repo/rpm/public.key
REPO
dnf install -y trivy

# 6. Jenkins (LTS)
curl -sL -o /etc/yum.repos.d/jenkins.repo https://pkg.jenkins.io/redhat-stable/jenkins.repo
rpm --import https://pkg.jenkins.io/redhat-stable/jenkins.io-2023.key
dnf install -y jenkins

# 7. Let jenkins and ec2-user run docker, then start Jenkins
usermod -aG docker jenkins
usermod -aG docker ec2-user
systemctl enable --now jenkins
