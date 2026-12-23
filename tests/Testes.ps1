# Testes do Otimizador do Windows. Usam dados simulados e não alteram o sistema.
$raiz = Split-Path $PSScriptRoot -Parent
$script:falhas = 0

function Test-Caso([string]$Nome, $Esperado, $Obtido) {
    if ("$Obtido" -eq "$Esperado") { Write-Host "OK     $Nome" -ForegroundColor Green }
    else { $script:falhas++; Write-Host "FALHA  $Nome (esperado: $Esperado; obtido: $Obtido)" -ForegroundColor Red }
}

$erros = $null
[void][Management.Automation.Language.Parser]::ParseFile("$raiz\Otimizador.ps1", [ref]$null, [ref]$erros)
Test-Caso 'sintaxe do programa' 0 $erros.Count

. "$raiz\Otimizador.ps1" -SoCarregar

# Versão igual em todos os lugares
$changelog = Get-Content "$raiz\CHANGELOG.md" -Raw -Encoding UTF8
$readme = Get-Content "$raiz\README.md" -Raw -Encoding UTF8
$codigo = Get-Content "$raiz\Otimizador.ps1" -Raw -Encoding UTF8
Test-Caso 'versão no CHANGELOG' $true $changelog.Contains("[$Versao]")
Test-Caso 'versão no README' $true ($readme.Contains("**Versão:** $Versao") -and $readme.Contains("-$Versao-blue"))
Test-Caso 'versão no cabeçalho' $true ($codigo -match "Versão:\s+$([regex]::Escape($Versao))\s")

# Trava dos serviços essenciais
Test-Caso 'Defender é protegido' $true (Test-Protegido 'WinDefend')
Test-Caso 'Hyper-V é protegido' $true (Test-Protegido 'vmms')
Test-Caso 'Fax não é protegido' $false (Test-Protegido 'Fax')
Test-Caso 'nenhum dispensável é protegido' 0 @($Dispensaveis.Keys | Where-Object { Test-Protegido $_ }).Count

# Classificação
function New-Servico($Nome, $Assinante, $Alertas = @()) { [pscustomobject]@{ Nome = $Nome; Assinante = $Assinante; Alertas = $Alertas } }
Test-Caso 'classe dispensável' 'dispensavel' (Get-Classe (New-Servico 'Fax' 'Microsoft Windows')).Tipo
Test-Caso 'classe risco' 'risco' (Get-Classe (New-Servico 'Xyz' '' @('sem assinatura'))).Tipo
Test-Caso 'classe terceiro' 'terceiro' (Get-Classe (New-Servico 'Xyz' 'Empresa Ltda')).Tipo
Test-Caso 'essencial com alerta continua essencial' 'essencial' (Get-Classe (New-Servico 'WinDefend' '' @('x'))).Tipo

# Escolha por número
Test-Caso 'escolha válida' 'a c' (@(Select-PorNumero '1,3' @('a', 'b', 'c')) -join ' ')
Test-Caso 'escolha inválida não devolve nada' 0 @(Select-PorNumero '1,9' @('a', 'b')).Count

# Regras do firewall
function New-Regra([string]$Texto) { ConvertFrom-RegraRegistro "v2.30|Active=TRUE|Dir=In|$Texto|Name=n|" }
function Test-Porta($Porta, $Regras, [bool]$Ligado = $true) {
    $escuta = [pscustomobject]@{ Protocolo = 6; Porta = $Porta; Processo = 100; Caminho = 'C:\a\app.exe'; Programa = 'app'; Servicos = @() }
    (Get-PortaAvaliada @($escuta) @($Regras) 2 $Ligado $false).Aberta
}
$libera = 'Action=Allow|Protocol=6'
Test-Caso 'porta liberada' $true (Test-Porta 80 (New-Regra "$libera|LPort=80"))
Test-Caso 'porta fora do intervalo' $false (Test-Porta 5011 (New-Regra "$libera|LPort2_10=5000-5010"))
Test-Caso 'bloqueio tem prioridade' $false (Test-Porta 80 @((New-Regra "$libera|LPort=80"), (New-Regra 'Action=Block|Protocol=6')))
Test-Caso 'regra de outro perfil' $false (Test-Porta 80 (New-Regra "$libera|Profile=Public|LPort=80"))
Test-Caso 'regra de Wi-Fi Direct' $false (Test-Porta 80 (New-Regra "$libera|TTK2_27=WFDKmDriver"))
Test-Caso 'firewall desligado' $true (Test-Porta 80 @() $false)

if ($script:falhas) { Write-Host "`n$($script:falhas) teste(s) com falha." -ForegroundColor Red; exit 1 }
Write-Host "`nTodos os testes passaram." -ForegroundColor Green
exit 0
