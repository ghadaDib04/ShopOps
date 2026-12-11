#!/bin/bash
# S4-M01 / S4-M02 / S4-M05: install Jenkins and CI/CD tools on Amazon Linux 2023.
set -euxo pipefail
exec > /var/log/user-data.log 2>&1

fallocate -l 2G /swapfile
chmod 600 /swapfile
mkswap /swapfile
swapon /swapfile
echo '/swapfile none swap sw 0 0' >> /etc/fstab

dnf install -y git docker fontconfig java-21-amazon-corretto
systemctl enable --now docker

command -v aws >/dev/null || dnf install -y awscli-2

KUBECTL_VERSION="$(curl -sL https://dl.k8s.io/release/stable.txt)"
curl -sL -o /usr/local/bin/kubectl "https://dl.k8s.io/release/${KUBECTL_VERSION}/bin/linux/amd64/kubectl"
chmod +x /usr/local/bin/kubectl

cat > /etc/yum.repos.d/trivy.repo << 'REPO'
[trivy]
name=Trivy repository
baseurl=https://aquasecurity.github.io/trivy-repo/rpm/releases/$basearch/
gpgcheck=1
enabled=1
gpgkey=https://aquasecurity.github.io/trivy-repo/rpm/public.key
REPO
dnf install -y trivy

curl -sL -o /etc/yum.repos.d/jenkins.repo https://pkg.jenkins.io/redhat-stable/jenkins.repo
rpm --import https://pkg.jenkins.io/redhat-stable/jenkins.io-2023.key
dnf install -y jenkins

set +x
JENKINS_ADMIN_PASSWORD="$(aws ssm get-parameter --region us-east-1 --name /shopops/jenkins-admin --with-decryption --query Parameter.Value --output text)"
GITHUB_TOKEN="$(aws ssm get-parameter --region us-east-1 --name /shopops/github-token --with-decryption --query Parameter.Value --output text)"
EKS_KUBECONFIG_B64="$(aws ssm get-parameter --region us-east-1 --name /shopops/jenkins-kubeconfig --with-decryption --query Parameter.Value --output text 2>/dev/null || echo 'e30=')"
umask 077
printf 'JENKINS_ADMIN_PASSWORD="%s"\nGITHUB_TOKEN="%s"\nEKS_KUBECONFIG_B64="%s"\n' \
  "$JENKINS_ADMIN_PASSWORD" "$GITHUB_TOKEN" "$EKS_KUBECONFIG_B64" > /etc/jenkins-secrets.env
umask 022
set -x

CONFIG_BRANCH="21-s4-m05---deploy-stage-jenkins-updates-the-cluster-and-checks-the-rollout"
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
