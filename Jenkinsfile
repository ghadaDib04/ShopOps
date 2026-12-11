pipeline {
  agent any

  options {
    timestamps()
    timeout(time: 40, unit: 'MINUTES')
  }

  environment {
    AWS_REGION = 'us-east-1'
    REPO       = 'retail-ui'
  }

  stages {
    stage('Init') {
      steps {
        script {
          def account = sh(script: 'aws sts get-caller-identity --query Account --output text', returnStdout: true).trim()
          def sha     = sh(script: 'git rev-parse --short HEAD', returnStdout: true).trim()
          env.REGISTRY = "${account}.dkr.ecr.${AWS_REGION}.amazonaws.com"
          env.TAG      = "${BUILD_NUMBER}-${sha}"
          env.IMAGE    = "${env.REGISTRY}/${REPO}:${env.TAG}"
          echo "Image: ${env.IMAGE}"
        }
      }
    }

    stage('Build') {
      steps {
        sh 'docker build -t $IMAGE src/ui'
      }
    }

    stage('Trivy scan') {
      steps {
        sh 'mkdir -p /var/tmp/trivy-cache && TMPDIR=/var/tmp trivy image --cache-dir /var/tmp/trivy-cache --severity CRITICAL --ignore-unfixed --exit-code 1 --no-progress $IMAGE'
      }
    }

    stage('Push') {
      steps {
        sh 'aws ecr get-login-password --region $AWS_REGION | docker login --username AWS --password-stdin $REGISTRY'
        sh 'docker push $IMAGE'
      }
    }

    stage('Deploy') {
      steps {
        withCredentials([file(credentialsId: 'eks-kubeconfig', variable: 'KUBECONFIG')]) {
          sh '''
            kubectl auth can-i patch deployments -n retail
            kubectl set image deployment/ui ui=$IMAGE -n retail
            kubectl rollout status deployment/ui -n retail --timeout=180s
          '''
        }
      }
    }
  }

  post {
    always {
      sh 'docker image prune -f || true'
      deleteDir()
    }
  }
}
