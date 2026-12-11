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

# 7. Read the two secrets from SSM Parameter Store (the instance role allows it)
# Tracing is turned off here: set -x would print the secrets in the log.
set +x
JENKINS_ADMIN_PASSWORD="$(aws ssm get-parameter --region us-east-1 --name /shopops/jenkins-admin --with-decryption --query Parameter.Value --output text)"
GITHUB_TOKEN="$(aws ssm get-parameter --region us-east-1 --name /shopops/github-token --with-decryption --query Parameter.Value --output text)"
umask 077
printf 'JENKINS_ADMIN_PASSWORD="%s"\nGITHUB_TOKEN="%s"\n' "$JENKINS_ADMIN_PASSWORD" "$GITHUB_TOKEN" > /etc/jenkins-secrets.env
umask 022
set -x

# 8. Download the jenkins/ config from the private repo (token given through GIT_ASKPASS, never in a URL)
# The branch is not merged into main yet: change it to main once the PRs are merged.
CONFIG_BRANCH="20-s4-m04---github-webhook-trigger-and-a-script-to-refresh-it-each-session"
set +x
cat > /tmp/askpass.sh << 'ASK'
#!/bin/sh
echo "$GITHUB_TOKEN"
ASK
chmod 700 /tmp/askpass.sh
GITHUB_TOKEN="$GITHUB_TOKEN" GIT_ASKPASS=/tmp/askpass.sh GIT_TERMINAL_PROMPT=0 \
  git clone --depth 1 --branch "$CONFIG_BRANCH" https://ghadaDib04@github.com/ghadaDib04/ShopOps.git /tmp/shopops
rm -f /tmp/askpass.sh
set -x

# 9. Install the plugins listed in jenkins/plugins.txt
PM_VERSION="$(curl -s https://api.github.com/repos/jenkinsci/plugin-installation-manager-tool/releases/latest | grep -m1 '"tag_name"' | cut -d '"' -f 4)"
curl -sL -o /tmp/jenkins-plugin-manager.jar \
  "https://github.com/jenkinsci/plugin-installation-manager-tool/releases/download/${PM_VERSION}/jenkins-plugin-manager-${PM_VERSION}.jar"
mkdir -p /var/lib/jenkins/plugins
java -jar /tmp/jenkins-plugin-manager.jar \
  --war /usr/share/java/jenkins.war \
  --plugin-file /tmp/shopops/jenkins/plugins.txt \
  --plugin-download-directory /var/lib/jenkins/plugins
cp /tmp/shopops/jenkins/casc.yaml /var/lib/jenkins/casc.yaml
chown -R jenkins:jenkins /var/lib/jenkins

# 10. Start Jenkins with the secrets, the CasC file, and without the setup wizard
mkdir -p /etc/systemd/system/jenkins.service.d
cat > /etc/systemd/system/jenkins.service.d/override.conf << 'OVERRIDE'
[Service]
EnvironmentFile=/etc/jenkins-secrets.env
Environment="CASC_JENKINS_CONFIG=/var/lib/jenkins/casc.yaml"
Environment="JAVA_OPTS=-Djava.awt.headless=true -Djenkins.install.runSetupWizard=false"
OVERRIDE
usermod -aG docker jenkins
usermod -aG docker ec2-user
systemctl daemon-reload
systemctl enable --now jenkins
