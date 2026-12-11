# Private repo + private GHCR image'ları için cluster'a erişim bilgisi ekler.
# Token gizli girilir; diske, Git'e veya komut satırına yazılmaz (kubectl'e stdin ile gider).
#
# Gereken token: GitHub "Personal access token (classic)", scope'lar:
#   - repo           -> ArgoCD private repo'yu okuyabilsin
#   - read:packages  -> kind GHCR'dan image çekebilsin
# (Fine-grained token GHCR'ı desteklemiyor. Gerçek ortamda: repo için salt-okunur deploy key,
#  registry için ayrı bir robot hesabı. Local demo için tek token pratik bir basitleştirme.)
#
# Kullanım: powershell -ExecutionPolicy Bypass -File bootstrap\credentials.ps1
$ErrorActionPreference = 'Stop'
$repoUrl  = 'https://github.com/BerkayKiymaz1/vfcase.git'
$ghUser   = 'BerkayKiymaz1'
$appNamespaces = @('dev', 'prod')

kubectl config use-context kind-vfcase | Out-Null

$secure = Read-Host -AsSecureString 'GitHub token (repo + read:packages)'
$bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
try {
    $token = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    if ([string]::IsNullOrWhiteSpace($token)) { throw 'Token boş.' }

    # 1) ArgoCD repo erişimi
    $repoSecret = @{
        apiVersion = 'v1'; kind = 'Secret'
        metadata   = @{ name = 'repo-vfcase'; namespace = 'argocd'
                        labels = @{ 'argocd.argoproj.io/secret-type' = 'repository' } }
        stringData = @{ type = 'git'; url = $repoUrl; username = $ghUser; password = $token }
    } | ConvertTo-Json -Depth 5
    $repoSecret | kubectl apply -f - | Out-Host

    # 2) GHCR image çekme secret'ı (her uygulama namespace'ine)
    $auth = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes("${ghUser}:$token"))
    $dockerConfig = @{ auths = @{ 'ghcr.io' = @{ auth = $auth } } } | ConvertTo-Json -Depth 5 -Compress
    $dockerConfigB64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($dockerConfig))
    foreach ($ns in $appNamespaces) {
        kubectl create namespace $ns --dry-run=client -o yaml | kubectl apply -f - | Out-Null
        $pull = @{
            apiVersion = 'v1'; kind = 'Secret'; type = 'kubernetes.io/dockerconfigjson'
            metadata   = @{ name = 'ghcr-pull'; namespace = $ns }
            data       = @{ '.dockerconfigjson' = $dockerConfigB64 }
        } | ConvertTo-Json -Depth 5
        $pull | kubectl apply -f - | Out-Host
    }
}
finally {
    [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    Remove-Variable token, auth, dockerConfig, dockerConfigB64 -ErrorAction SilentlyContinue
}

Write-Host "`nTamam. Simdi bootstrap/up.sh'i tekrar calistirin (root uygulamayi kurar)." -ForegroundColor Green
