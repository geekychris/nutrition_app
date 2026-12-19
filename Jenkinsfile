// pr-check for the Apple app: runs on the m1 Mac agent (label 'macos').
pipeline {
    agent { label 'macos' }
    options {
        timeout(time: 45, unit: 'MINUTES')
        timestamps()
    }
    stages {
        stage('Build & Test') {
            steps {
                // xcodebuild test (iOS Simulator, CODE_SIGNING_ALLOWED=NO) under the shared Xcode lock
                sh 'bash scripts/ci-xcode.sh'
            }
        }
    }
    post {
        always {
            archiveArtifacts artifacts: 'build/*.log', allowEmptyArchive: true
        }
    }
}
