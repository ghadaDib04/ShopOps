# Jenkins Cluster Access Strategy (`S4-M05`)

## Context & Problem Statement
The Jenkins controller runs on an EC2 instance (`shopops-jenkins`) using the AWS Academy instance profile `LabInstanceProfile` (`LabRole`). When Jenkins attempts to deploy to the EKS cluster (`eks-shopops`), Kubernetes rejects API requests (`Unauthorized`) even though AWS CLI calls succeed.

### Why IAM Access Entries Cannot Be Used for `LabRole`
In AWS Academy Learner Lab, only one IAM role (`LabRole`) is available for EC2 workloads. Because `LabRole` is already assigned as the EKS managed node group role (`node_role_arn`), EKS automatically registers `arn:aws:iam::<account>:role/LabRole` as an Access Entry of type `EC2_LINUX`:
- EKS prohibits creating a duplicate `STANDARD` Access Entry for the same IAM principal ARN.
- AWS forbids associating cluster-level access policies (such as `AmazonEKSClusterAdminPolicy`) with an `EC2_LINUX` Access Entry.

## Chosen Solution: Kubernetes RBAC (`ServiceAccount` + `Role`)
To decouple Jenkins cluster authentication from AWS IAM and enforce least privilege, we authenticate Jenkins using a dedicated Kubernetes `ServiceAccount` scoped strictly to the `retail` namespace:

1. **RBAC Manifest (`k8s/rbac-jenkins.yaml`):**
   - `ServiceAccount`: `jenkins-deployer` in namespace `retail`.
   - `Role`: `jenkins-deployer-role` granting only `get`, `list`, `watch`, and `patch` on `deployments` and `replicasets` (`apps`), and `get`, `list`, `watch` on `pods` (`""`).
   - `RoleBinding`: `jenkins-deployer-binding` binding `jenkins-deployer` to `jenkins-deployer-role`.
2. **Automated Token & Kubeconfig Provisioning (`scripts/setup_jenkins_kubeconfig.sh`):**
   - Executed at the end of `make up` after `kubectl apply -k k8s/`.
   - Generates a time-bound token (`kubectl create token jenkins-deployer -n retail --duration=24h`), builds a standalone `kubeconfig`, stores it encrypted in AWS SSM Parameter Store (`/shopops/jenkins-kubeconfig`), and injects it into Jenkins via JCasC (`eks-kubeconfig` secret file credential).
3. **Pipeline Execution (`Jenkinsfile`):**
   - The `Deploy` stage binds `eks-kubeconfig` to `KUBECONFIG` via `withCredentials([file(...)])`, runs `kubectl set image deployment/ui ui=$IMAGE -n retail`, and verifies health with `kubectl rollout status deployment/ui -n retail --timeout=180s`.

## Trade-offs
- **Advantages:**
  - **Least Privilege:** Jenkins has zero `cluster-admin` privileges and can only update deployments within the `retail` namespace.
  - **Ephemeral & Secret-Free Git:** Tokens expire automatically after 24 hours, are generated per session in `make up`, and are never committed to the repository.
  - **Image Pulls:** Worker nodes still pull images from Amazon ECR seamlessly using their `LabRole` node IAM permissions.
- **Limitations:**
  - Requires `scripts/setup_jenkins_kubeconfig.sh` to refresh the token in SSM/Jenkins whenever the EKS cluster is recreated via `make up`.
