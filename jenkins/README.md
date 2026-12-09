# Jenkins: self-configuring (S4-M02)

Jenkins runs on one EC2 instance created by Terraform (`terraform/modules/jenkins`, S4-M01).
`make down` destroys it every session, so everything it needs is rebuilt at boot: plugins,
admin user, GitHub credential and the `shopops-ui` job. No click in the Jenkins UI.

## Files
- `jenkins/plugins.txt`: ids of the plugins to install.
- `jenkins/casc.yaml`: Jenkins Configuration as Code. Creates the `admin` user, the `github-token`
  credential and the pipeline job `shopops-ui` (reads `Jenkinsfile` from branch `main`).
  Secrets are `${...}` placeholders filled from environment variables.
- `terraform/modules/jenkins/user-data.sh`: first-boot script that ties everything together.

## One-time setup per AWS account (by hand, never in Git)
Two SecureString parameters in SSM Parameter Store (us-east-1):

| Name | Content |
|---|---|
| `/shopops/jenkins-admin` | password of the Jenkins `admin` user (you choose it) |
| `/shopops/github-token` | GitHub token that can read the repository contents |

Type the values hidden (zsh `read -s`): they never appear on screen, in the shell history or in Git.

```bash
read -s "JPW?Jenkins admin password: "; echo
aws ssm put-parameter --region us-east-1 --name /shopops/jenkins-admin --type SecureString --overwrite --value "$JPW"
unset JPW

read -s "GHT?GitHub token: "; echo
aws ssm put-parameter --region us-east-1 --name /shopops/github-token --type SecureString --overwrite --value "$GHT"
unset GHT
```

- Do not use `"` or `\` in a value: the env file written at boot uses double quotes.
- Check a value was really saved without printing it: the command below prints its length + 1.
  `aws ssm get-parameter --region us-east-1 --name /shopops/github-token --with-decryption --query Parameter.Value --output text | wc -c`
- Token: the repository belongs to `ghadaDib04`. A fine-grained token created from another
  member's account did not see it, so a classic token with the `repo` scope was used.
  It is broad: revoke it on GitHub when the project ends.

## What happens at boot (`user-data.sh`)
1. Installs Docker, Java 21, Jenkins, Trivy, kubectl and the AWS CLI (S4-M01).
2. Reads the two parameters with the instance role (`LabRole`) and writes them to
   `/etc/jenkins-secrets.env` (owner root, mode 600). Shell tracing is off during this step so the
   boot log does not show them.
3. Clones this repository with the token through `GIT_ASKPASS` (the token is never in a URL).
4. Installs the plugins of `plugins.txt` with the Jenkins Plugin Manager and copies `casc.yaml`
   to `/var/lib/jenkins`.
5. Adds a systemd override: loads the env file, sets `CASC_JENKINS_CONFIG`, skips the setup
   wizard. Then starts Jenkins.

Only the parameter names are in the script. No secret is in Git, in the Terraform state or in
the user-data text.

## How to test
1. Create the instance (`make up`, or only `-target=module.network -target=module.jenkins`).
2. Wait about 5 minutes, then open `terraform -chdir=terraform/envs/lab output jenkins_url`
   (reachable from the admin IP only).
3. Log in as `admin`: the job `shopops-ui` is there and Manage Jenkins > Credentials shows `github-token`.
4. Boot log (no SSH key, use SSM): run `tail -n 40 /var/log/user-data.log` on the instance with
   `aws ssm send-command --document-name AWS-RunShellScript`.

The secrets are read once, at first boot. After changing a parameter, replace the instance:
`terraform -chdir=terraform/envs/lab apply -replace=module.jenkins.aws_instance.jenkins -target=module.jenkins`

## Known limits
- `CONFIG_BRANCH` in `user-data.sh` points to the S4-M02 branch because the PRs are not merged.
  Change it to `main` after the merge, otherwise boot fails once that branch is deleted.
- The job reads `Jenkinsfile` from `main`. That file comes with S4-M03, so a build would fail until then.
- Not tested: a full `make down` then `make up` cycle. Tested by replacing only the Jenkins
  instance (command above): the job was present with no manual step.
- The secrets are in clear in `/etc/jenkins-secrets.env` (root only) and in the Jenkins
  environment, and any Jenkins admin can use the credential. Accepted for a Learner Lab.
