<#
.SYNOPSIS
    Otimizador do Windows: limpeza, serviços e firewall em um menu simples.

.DESCRIPTION
    Abra pelo arquivo Otimizador.bat. O menu roda como usuário comum; só as tarefas
    que precisam pedem permissão de administrador. Não altera máquinas virtuais,
    documentos, navegadores nem programas instalados.

.NOTES
    Autor:   rafaelbzonta
    Versão:  1.0.0
    Data:    2026-12-22
    Licença: MIT
#>
param([string]$Acao, [switch]$SoCarregar)

$Versao = '1.0.0'
$Dias = 7
$ArquivoBackup = Join-Path $PSScriptRoot 'backup-ajustes.json'
$PlanoAltoDesempenho = '8c5e7fda-e8bf-4a96-9a85-a6e23a8c635c'
$Ajustes = @(
    @{ Caminho = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Themes\Personalize'; Nome = 'EnableTransparency'; Valor = 0; Tipo = 'DWord' }
    @{ Caminho = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\Advanced'; Nome = 'TaskbarAnimations'; Valor = 0; Tipo = 'DWord' }
    @{ Caminho = 'HKCU:\Control Panel\Desktop\WindowMetrics'; Nome = 'MinAnimate'; Valor = '0'; Tipo = 'String' }
)

function Confirm-Acao([string]$Pergunta) { (Read-Host "$Pergunta (S/N)") -match '^\s*s' }

function Format-Tamanho([long]$Bytes) {
    if ($Bytes -ge 1GB) { '{0:N1} GB' -f ($Bytes / 1GB) } else { '{0:N0} MB' -f ($Bytes / 1MB) }
}

# Lista arquivos sem entrar em atalhos de pasta (junções e links), para nunca sair da pasta indicada.
function Get-ArquivoAntigo([string]$Pasta, [int]$IdadeDias) {
    $limite = (Get-Date).AddDays(-$IdadeDias)
    $pilha = New-Object System.Collections.Stack
    if (Test-Path -LiteralPath $Pasta) { $pilha.Push($Pasta) }
    while ($pilha.Count) {
        foreach ($item in @(Get-ChildItem -LiteralPath $pilha.Pop() -Force -ErrorAction SilentlyContinue)) {
            if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
            if ($item.PSIsContainer) { $pilha.Push($item.FullName) }
            elseif ($item.LastWriteTime -lt $limite -and $item.CreationTime -lt $limite) { $item }
        }
    }
}

function Remove-Arquivo($Arquivos) {
    [long]$liberado = 0; $emUso = 0
    foreach ($a in $Arquivos) {
        $tamanho = $a.Length
        try { Remove-Item -LiteralPath $a.FullName -Force -ErrorAction Stop; $liberado += $tamanho } catch { $emUso++ }
    }
    Write-Host "Liberado: $(Format-Tamanho $liberado). Arquivos mantidos por estarem em uso ou protegidos: $emUso." -ForegroundColor Green
}

function Show-Diagnostico {
    $so = Get-CimInstance Win32_OperatingSystem
    Write-Host "`nMemória livre: $(Format-Tamanho ($so.FreePhysicalMemory * 1KB)) de $(Format-Tamanho ($so.TotalVisibleMemorySize * 1KB))"
    Write-Host "Ligado desde: $($so.LastBootUpTime.ToString('dd/MM/yyyy HH:mm'))"
    Write-Host "`nDiscos:"
    foreach ($d in Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' -and $_.Size } | Sort-Object DriveLetter) {
        $cor = if ($d.SizeRemaining / $d.Size -lt 0.1) { 'Yellow' } else { 'Gray' }
        Write-Host "  $($d.DriveLetter): $(Format-Tamanho $d.SizeRemaining) livres de $(Format-Tamanho $d.Size)" -ForegroundColor $cor
    }
    Write-Host "`nProgramas que mais usam memória (a das máquinas virtuais pode não aparecer aqui):"
    Get-Process | Group-Object ProcessName | ForEach-Object {
        [pscustomobject]@{ Nome = $_.Name; Memoria = ($_.Group | Measure-Object WorkingSet64 -Sum).Sum }
    } | Sort-Object Memoria -Descending | Select-Object -First 8 | ForEach-Object {
        Write-Host ('  {0,-30} {1}' -f $_.Nome, (Format-Tamanho $_.Memoria))
    }
}

function Clear-Temporario([string]$Pasta) {
    Write-Host "`nAnalisando $Pasta ..."
    $arquivos = @(Get-ArquivoAntigo $Pasta $Dias)
    if (-not $arquivos.Count) { Write-Host "Nada com mais de $Dias dias para limpar."; return }
    $total = ($arquivos | Measure-Object Length -Sum).Sum
    Write-Host "$($arquivos.Count) arquivos com mais de $Dias dias, somando $(Format-Tamanho $total)."
    if (Confirm-Acao 'Apagar definitivamente?') { Remove-Arquivo $arquivos }
}

function Clear-CacheUpdate {
    if (Test-Path 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\WindowsUpdate\Auto Update\RebootRequired') {
        Write-Host "`nHá uma atualização aguardando reinício. Reinicie o PC antes de limpar o cache do Windows Update." -ForegroundColor Yellow
        return
    }
    $pasta = Join-Path $env:SystemRoot 'SoftwareDistribution\Download'
    $total = (Get-ArquivoAntigo $pasta 0 | Measure-Object Length -Sum).Sum
    Write-Host "`nCache de downloads do Windows Update: $(Format-Tamanho $total). O Windows baixa de novo o que precisar."
    if (-not $total -or -not (Confirm-Acao 'Limpar?')) { return }
    $ativos = @(Get-Service wuauserv, bits | Where-Object Status -eq 'Running')
    try {
        $ativos | Stop-Service -Force -ErrorAction Stop
        Remove-Arquivo @(Get-ArquivoAntigo $pasta 0)
    } catch { Write-Host "Não foi possível limpar: $($_.Exception.Message)" -ForegroundColor Red }
    finally { $ativos | Start-Service -ErrorAction SilentlyContinue }
}

function Clear-Lixeira {
    $itens = @((New-Object -ComObject Shell.Application).Namespace(10).Items())
    if (-not $itens.Count) { Write-Host "`nA Lixeira está vazia."; return }
    Write-Host "`nA Lixeira tem $($itens.Count) itens. Alguns deles:"
    $itens | Select-Object -First 10 | ForEach-Object { Write-Host "  $($_.Name)" }
    if (Confirm-Acao 'Esvaziar a Lixeira de todos os discos? Não dá para desfazer') {
        try { Clear-RecycleBin -Force -ErrorAction Stop; Write-Host 'Lixeira esvaziada.' -ForegroundColor Green }
        catch { Write-Host "Não foi possível esvaziar: $($_.Exception.Message)" -ForegroundColor Red }
    }
}

function Show-Inicializacao {
    Write-Host "`nProgramas registrados para abrir com o Windows (inclui os já desativados):"
    Get-CimInstance Win32_StartupCommand | Sort-Object Name -Unique | ForEach-Object { Write-Host "  $($_.Name)" }
    Write-Host "`nNo Gerenciador de Tarefas, clique com o botão direito no que não precisa e escolha Desabilitar."
    Write-Host 'Não desative antivírus nem drivers.'
    if (Confirm-Acao 'Abrir o Gerenciador de Tarefas?') { Start-Process taskmgr.exe -ArgumentList '/0 /startup' }
}

function Get-PlanoAtual {
    if ("$(powercfg /getactivescheme)" -match '[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}') { $Matches[0] }
}

function Save-Ajuste {
    if (Test-Path -LiteralPath $ArquivoBackup) { return }   # preserva sempre o estado original
    $registro = foreach ($a in $Ajustes) {
        $atual = Get-ItemProperty -Path $a.Caminho -Name $a.Nome -ErrorAction SilentlyContinue
        [pscustomobject]@{ Caminho = $a.Caminho; Nome = $a.Nome; Tipo = $a.Tipo; Existia = [bool]$atual; Valor = $(if ($atual) { $atual.($a.Nome) }) }
    }
    [pscustomobject]@{ Plano = (Get-PlanoAtual); Registro = @($registro) } | ConvertTo-Json -Depth 4 |
        Set-Content -LiteralPath $ArquivoBackup -Encoding UTF8 -ErrorAction Stop
}

function Set-Registro {
    foreach ($a in $Ajustes) {
        if (-not (Test-Path $a.Caminho)) { New-Item -Path $a.Caminho -Force | Out-Null }
        New-ItemProperty -Path $a.Caminho -Name $a.Nome -Value $a.Valor -PropertyType $a.Tipo -Force -ErrorAction Stop | Out-Null
    }
}

function Restore-Registro($Registro) {
    foreach ($r in $Registro) {
        if ($r.Existia) { New-ItemProperty -Path $r.Caminho -Name $r.Nome -Value $r.Valor -PropertyType $r.Tipo -Force -ErrorAction Stop | Out-Null }
        else { Remove-ItemProperty -Path $r.Caminho -Name $r.Nome -ErrorAction SilentlyContinue }
    }
}

function Enable-ModoDesempenho {
    Write-Host "`nDesliga transparências e animações e ativa o plano de energia Alto desempenho (gasta um pouco mais de energia)."
    if (-not (Confirm-Acao 'Aplicar? Dá para desfazer pelo menu')) { return }
    try {
        Save-Ajuste
        Set-Registro
        powercfg /setactive $PlanoAltoDesempenho
        if ($LASTEXITCODE) { Write-Host 'O plano Alto desempenho não está disponível; o plano atual foi mantido.' -ForegroundColor Yellow }
        Write-Host 'Pronto. Saia da conta e entre de novo para tudo valer.' -ForegroundColor Green
    } catch { Write-Host "Falhou: $($_.Exception.Message)" -ForegroundColor Red }
}

function Undo-ModoDesempenho {
    if (-not (Test-Path -LiteralPath $ArquivoBackup)) { Write-Host "`nNão há ajustes para desfazer."; return }
    if (-not (Confirm-Acao "`nVoltar aos ajustes originais?")) { return }
    try {
        $b = Get-Content -LiteralPath $ArquivoBackup -Raw -Encoding UTF8 | ConvertFrom-Json
        Restore-Registro $b.Registro
        if ($b.Plano) { powercfg /setactive $b.Plano; if ($LASTEXITCODE) { throw 'não foi possível voltar o plano de energia.' } }
        Remove-Item -LiteralPath $ArquivoBackup
        Write-Host 'Ajustes originais restaurados. Saia da conta e entre de novo para tudo valer.' -ForegroundColor Green
    } catch { Write-Host "Falhou: $($_.Exception.Message)" -ForegroundColor Red }
}

function Optimize-Ssd {
    foreach ($v in Get-Volume | Where-Object { $_.DriveLetter -and $_.DriveType -eq 'Fixed' }) {
        Write-Host "Otimizando $($v.DriveLetter): ..."
        try { Optimize-Volume -DriveLetter $v.DriveLetter -ReTrim -ErrorAction Stop; Write-Host '  Concluído.' -ForegroundColor Green }
        catch { Write-Host "  Falhou: $($_.Exception.Message)" -ForegroundColor Yellow }
    }
}

function Clear-Componentes {
    Write-Host 'Remove versões antigas de componentes do Windows. Pode demorar vários minutos; não feche a janela.'
    if (-not (Confirm-Acao 'Continuar?')) { return }
    dism.exe /Online /Cleanup-Image /StartComponentCleanup
    if ($LASTEXITCODE -in 0, 3010) { Write-Host 'Concluído.' -ForegroundColor Green } else { Write-Host "O DISM terminou com o código $LASTEXITCODE." -ForegroundColor Red }
}

# ---- Desativação de serviços dispensáveis, com risco ou de outras empresas ----
$ArquivoServicos = Join-Path $PSScriptRoot 'backup-servicos.json'

# Serviços do Windows que a maioria das pessoas pode desativar. Para ampliar, acrescente uma linha.
$Dispensaveis = @{
    'DiagTrack'             = 'telemetria da Microsoft; não afeta o uso normal'
    'dmwappushservice'      = 'mensagens de telemetria; não afeta o uso normal'
    'Spooler'               = 'mantenha se imprime ou usa a impressora de PDF do Windows'
    'Fax'                   = 'só serve para enviar e receber fax'
    'lfsvc'                 = 'mapas e clima deixam de achar sua localização'
    'SEMgrSvc'              = 'só serve para pagamento por aproximação'
    'MapsBroker'            = 'só serve para mapas offline'
    'RetailDemo'            = 'modo de demonstração de loja'
    'WalletService'         = 'carteira digital do Windows'
    'WMPNetworkSvc'         = 'compartilha a biblioteca do Windows Media Player na rede'
    'XblAuthManager'        = 'mantenha se usa o Xbox no PC'
    'XblGameSave'           = 'mantenha se usa o Xbox no PC'
    'XboxNetApiSvc'         = 'mantenha se usa o Xbox no PC'
    'XboxGipSvc'            = 'mantenha se usa controle ou acessório de Xbox'
    'GamingServices'        = 'o Windows costuma recusar; se não joga, desinstale'
    'GamingServicesNet'     = 'o Windows costuma recusar; se não joga, desinstale'
    'PhoneSvc'              = 'recursos de telefonia; mantenha se faz ligações pelo PC'
    'wisvc'                 = 'só serve para o programa Windows Insider'
    'RemoteRegistry'        = 'permite alterar o Registro pela rede; melhor desativado'
    'SharedRealitySvc'      = 'só serve para realidade mista'
    'spectrum'              = 'só serve para realidade mista'
    'perceptionsimulation'  = 'só serve para realidade mista'
    'MixedRealityOpenXRSvc' = 'só serve para realidade mista'
    'WpcMonSvc'             = 'mantenha se usa o controle dos pais'
    'icssvc'                = 'mantenha se usa o PC como ponto de acesso Wi-Fi'
    'AJRouter'              = 'comunicação com aparelhos inteligentes; raramente usado'
    'MSiSCSI'               = 'só serve para discos de rede iSCSI'
    'SNMPTRAP'              = 'monitoramento de redes corporativas'
}

# Nunca podem ser desativados por este programa: base do Windows, segurança, rede, atualizações, áudio e Hyper-V.
$Protegidos = @(
    'RpcSs', 'RpcEptMapper', 'DcomLaunch', 'LSM', 'SamSs', 'KeyIso', 'VaultSvc', 'CryptSvc', 'EventLog', 'EventSystem', 'SENS',
    'PlugPlay', 'Power', 'ProfSvc', 'UserManager', 'Schedule', 'BrokerInfrastructure', 'SystemEventsBroker', 'TimeBrokerSvc',
    'CoreMessagingRegistrar', 'gpsvc', 'Winmgmt', 'Appinfo', 'StateRepository', 'StorSvc', 'DeviceInstall', 'ShellHWDetection',
    'Themes', 'FontCache', 'TokenBroker', 'VSS', 'swprv', 'W32Time',
    'WinDefend', 'WdNisSvc', 'WdFilter', 'Sense', 'MDCoreSvc', 'SecurityHealthService', 'wscsvc', 'mpssvc', 'BFE',
    'Dhcp', 'Dnscache', 'nsi', 'NlaSvc', 'netprofm', 'Netman', 'NetSetupSvc', 'NcbService', 'Wcmsvc', 'WlanSvc', 'lmhosts', 'iphlpsvc',
    'WinHttpAutoProxySvc', 'LanmanWorkstation', 'LanmanServer',
    'wuauserv', 'UsoSvc', 'WaaSMedicSvc', 'TrustedInstaller', 'msiserver', 'BITS', 'DoSvc', 'AppXSvc', 'ClipSVC', 'InstallService',
    'Audiosrv', 'AudioEndpointBuilder', 'vmms', 'vmcompute', 'HvHost', 'hns', 'nvagent', 'SharedAccess'
)

function Test-Protegido([string]$Nome) { ($Nome -replace '_[0-9a-f]{5,}$', '') -in $Protegidos }

# Classifica um serviço analisado por Get-EstadoServico.
function Get-Classe($Servico) {
    if (Test-Protegido $Servico.Nome) { $tipo = 'essencial'; $aviso = 'essencial para o Windows; não desative' }
    elseif ($Servico.Alertas.Count) { $tipo = 'risco'; $aviso = 'tem sinal de alerta; avalie antes de manter' }
    elseif ($Dispensaveis.ContainsKey($Servico.Nome)) { $tipo = 'dispensavel'; $aviso = $Dispensaveis[$Servico.Nome] }
    elseif ($Servico.Assinante -match 'Hardware Compatibility|^NVIDIA|^Intel|^Advanced Micro|^Realtek') { $tipo = 'driver'; $aviso = 'faz parte de um driver; mantenha' }
    elseif ($Servico.Assinante -and $Servico.Assinante -notmatch '^Microsoft ') { $tipo = 'terceiro'; $aviso = "programa de $($Servico.Assinante); mantenha se você o usa" }
    else { $tipo = 'comum'; $aviso = 'componente da Microsoft; mantenha' }
    [pscustomobject]@{ Tipo = $tipo; Aviso = $aviso }
}

function Get-Servico([string]$Nome) { Get-CimInstance Win32_Service -Filter "Name='$($Nome -replace "'", "\'")'" }

function Get-Dependente([string]$Nome) {
    (Get-Service -Name $Nome -ErrorAction SilentlyContinue).DependentServices | Where-Object { $_ -and $_.StartType -ne 'Disabled' }
}

function Set-TipoInicio([string]$Nome, [string]$Tipo) {
    $saida = sc.exe config $Nome start= $Tipo
    if ($LASTEXITCODE -eq 5) { throw 'o Windows protege este serviço e negou o acesso (código 5).' }
    if ($LASTEXITCODE) { throw "o Windows recusou a alteração (código $LASTEXITCODE)." }
}

function Read-BackupServico {
    if (Test-Path -LiteralPath $ArquivoServicos) {
        Get-Content -LiteralPath $ArquivoServicos -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json | ForEach-Object { $_ }
    }
}

function Write-BackupServico($Lista) {
    $Lista = @($Lista | Where-Object { $_ })
    if ($Lista.Count) { ConvertTo-Json -InputObject $Lista | Set-Content -LiteralPath $ArquivoServicos -Encoding UTF8 -ErrorAction Stop }
    elseif (Test-Path -LiteralPath $ArquivoServicos) { Remove-Item -LiteralPath $ArquivoServicos -ErrorAction Stop }
}

function Disable-Servico([string]$Nome) {
    if (Test-Protegido $Nome) { Write-Host "  ${Nome}: essencial para o Windows; não será desativado." -ForegroundColor Red; return }
    $s = Get-Servico $Nome
    if (-not $s) { Write-Host "  ${Nome}: não existe neste PC."; return }
    if ($s.StartMode -eq 'Disabled') { Write-Host "  ${Nome}: já estava desativado."; return }
    $essenciais = @(Get-Dependente $Nome | Where-Object { Test-Protegido $_.Name })
    if ($essenciais.Count) {
        Write-Host "  ${Nome}: não será desativado, porque um serviço essencial depende dele ($($essenciais[0].DisplayName))." -ForegroundColor Red
        return
    }
    $tipo = if ($s.StartMode -ne 'Auto') { 'demand' } elseif ($s.DelayedAutoStart) { 'delayed-auto' } else { 'auto' }
    $anteriores = @(Read-BackupServico | Where-Object { $_.Nome -ne $Nome })
    Write-BackupServico ($anteriores + [pscustomobject]@{ Nome = $Nome; Tipo = $tipo; Rodando = ($s.State -eq 'Running') })
    try { Set-TipoInicio $Nome 'disabled' }
    catch {
        Write-BackupServico $anteriores
        Write-Host "  ${Nome}: não foi alterado; $($_.Exception.Message)" -ForegroundColor Red
        return
    }
    try {
        if ($s.State -eq 'Running') { Stop-Service -Name $Nome -Force -ErrorAction Stop }
        Write-Host "  ${Nome}: desativado." -ForegroundColor Green
    } catch { Write-Host "  ${Nome}: desativado, mas só vai parar quando você reiniciar o PC." -ForegroundColor Yellow }
}

function Restore-Servico($Item) {
    if ((Test-Protegido $Item.Nome) -or $Item.Tipo -notin 'auto', 'delayed-auto', 'demand') {
        Write-Host "  Registro inválido no backup, ignorado: $($Item.Nome)" -ForegroundColor Red
        return
    }
    if (-not (Get-Servico $Item.Nome)) {
        Write-BackupServico @(Read-BackupServico | Where-Object { $_.Nome -ne $Item.Nome })
        Write-Host "  $($Item.Nome): não existe mais neste PC; retirado do backup."
        return
    }
    try { Set-TipoInicio $Item.Nome $Item.Tipo }
    catch { Write-Host "  $($Item.Nome): não foi reativado; $($_.Exception.Message)" -ForegroundColor Red; return }
    Write-BackupServico @(Read-BackupServico | Where-Object { $_.Nome -ne $Item.Nome })
    try {
        if ($Item.Rodando) { Start-Service -Name $Item.Nome -ErrorAction Stop }
        Write-Host "  $($Item.Nome): reativado." -ForegroundColor Green
    } catch { Write-Host "  $($Item.Nome): reativado, mas só vai iniciar quando você reiniciar o PC." -ForegroundColor Yellow }
}

# Converte "1,3" nos itens escolhidos. Devolve nada se algum número for inválido.
function Select-PorNumero([string]$Texto, $Itens) {
    $partes = @($Texto -split '\s*,\s*' | Select-Object -Unique)
    if (@($partes | Where-Object { $_ -notmatch '^\d{1,3}$' -or [int]$_ -lt 1 -or [int]$_ -gt @($Itens).Count }).Count) {
        Write-Host 'Opção inválida. Nada foi alterado.'
        return
    }
    foreach ($n in $partes) { @($Itens)[[int]$n - 1] }
}

function Show-Reativacao {
    $salvos = @(Read-BackupServico)
    if (-not $salvos.Count) { Write-Host 'Não há serviços para reativar.'; return }
    Write-Host "`nDesativados por este programa:"
    for ($i = 0; $i -lt $salvos.Count; $i++) {
        $s = Get-Servico $salvos[$i].Nome
        $titulo = if ($s) { $s.DisplayName } else { 'não existe mais neste PC' }
        Write-Host ('{0,3}. {1} [{2}]' -f ($i + 1), $titulo, $salvos[$i].Nome)
    }
    $escolha = (Read-Host 'Números a reativar, T para todos ou 0 para voltar').Trim()
    if ($escolha -in '0', '') { return }
    $itens = if ($escolha -eq 'T') { $salvos } else { @(Select-PorNumero $escolha $salvos) }
    foreach ($item in $itens) { Restore-Servico $item }
}

function Show-MenuServico {
    try {
        Write-Host "`nAnalisando todos os serviços. Pode levar um minuto..."
        $conhecidos = $null
        if (Test-Path -LiteralPath $ArquivoConhecidos) {
            try { $conhecidos = @((Get-Content -LiteralPath $ArquivoConhecidos -Raw -Encoding UTF8 | ConvertFrom-Json).Servicos | ForEach-Object { $_.Chave }) } catch { }
        }
        $candidatos = foreach ($s in (Get-EstadoServico $null).Servicos) {
            $c = Get-Classe $s
            if ($c.Tipo -eq 'essencial' -and $s.Alertas.Count) {
                Write-Host "`nATENÇÃO: o serviço essencial $($s.Titulo) [$($s.Nome)] tem sinal de alerta: $($s.Alertas -join '; ')" -ForegroundColor Red
                Write-Host 'Não o desative. Faça uma verificação completa com o Defender.' -ForegroundColor Red
            }
            if ($c.Tipo -in 'risco', 'dispensavel', 'terceiro') {
                [pscustomobject]@{ Nome = $s.Nome; Titulo = $s.Titulo; Tipo = $c.Tipo; Aviso = $c.Aviso; Alertas = $s.Alertas; Arquivo = $s.Arquivo
                    Novo = ($conhecidos -and $s.Chave -notin $conhecidos) }
            }
        }
        $grupos = @(
            @{ Tipo = 'risco'; Titulo = 'COM SINAL DE RISCO'; Cor = 'Red' }
            @{ Tipo = 'dispensavel'; Titulo = 'DISPENSÁVEIS DO WINDOWS'; Cor = 'Cyan' }
            @{ Tipo = 'terceiro'; Titulo = 'DE OUTRAS EMPRESAS (desative só se não usa o programa)'; Cor = 'Cyan' }
        )
        while ($true) {
            $lista = @()
            foreach ($g in $grupos) {
                Write-Host "`n--- $($g.Titulo) ---" -ForegroundColor $g.Cor
                $quantos = 0
                foreach ($c in $candidatos | Where-Object Tipo -eq $g.Tipo | Sort-Object Titulo) {
                    $atual = Get-Servico $c.Nome
                    if (-not $atual -or $atual.StartMode -eq 'Disabled') { continue }
                    $lista += $c; $quantos++
                    $estado = if ($atual.State -eq 'Running') { 'em execução' } else { 'parado' }
                    $novo = if ($c.Novo) { ' NOVO' } else { '' }
                    Write-Host ("{0,3}. {1} [{2}] ({3}){4}" -f $lista.Count, $c.Titulo, $c.Nome, $estado, $novo)
                    Write-Host "       $($c.Aviso)" -ForegroundColor DarkGray
                    foreach ($a in $c.Alertas) { Write-Host "       ATENÇÃO: $a" -ForegroundColor Yellow }
                }
                if (-not $quantos) { Write-Host '  Nenhum ativo.' }
            }
            Write-Host "`nOs que estão parados não usam memória."
            Write-Host '  R. Reativar serviços que este programa desativou'
            Write-Host '  0. Voltar'
            $escolha = (Read-Host 'Números a desativar, separados por vírgula (ex.: 1,2)').Trim()
            if ($escolha -in '0', '') { return }
            if ($escolha -eq 'R') { Show-Reativacao; continue }
            $escolhidos = @(Select-PorNumero $escolha $lista)
            if (-not $escolhidos.Count) { continue }
            Write-Host "`nVou desativar:"
            foreach ($e in $escolhidos) {
                Write-Host "  $($e.Titulo) [$($e.Nome)]"
                $dep = @(Get-Dependente $e.Nome)
                if ($dep.Count) { Write-Host "     Também deixam de funcionar: $(($dep | ForEach-Object { $_.DisplayName }) -join ', ')" -ForegroundColor Yellow }
            }
            if (-not (Confirm-Acao 'Confirma? Dá para reativar depois')) { continue }
            foreach ($e in $escolhidos) { Disable-Servico $e.Nome }
            if (@($escolhidos | Where-Object Tipo -eq 'risco').Count) {
                Write-Host 'Desativar impede o serviço de iniciar, mas não remove um vírus. Faça uma verificação completa com o Defender.' -ForegroundColor Yellow
            }
        }
    } catch { Write-Host "Interrompido: $($_.Exception.Message)" -ForegroundColor Red }
}

# ---- Detecção de serviços novos: só lê e avisa, nunca altera serviços ----
$ArquivoConhecidos = Join-Path $PSScriptRoot 'servicos-conhecidos.json'

function Get-ListaServico { Get-CimInstance Win32_Service -ErrorAction Stop }

function Get-ArquivoServico($Servico) {
    $linha = [Environment]::ExpandEnvironmentVariables("$($Servico.PathName)").Trim()
    if ($linha -match '^"([^"]+)"') { $exe = $Matches[1] }
    elseif ($linha -match '^(.+?\.exe)(\s|$)') { $exe = $Matches[1] }
    else { $exe = ($linha -split '\s')[0] }
    $dll = $null
    if ($exe -match '\\svchost\.exe$') {
        $raiz = 'HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Services'
        $modelo = $Servico.Name -replace '_[0-9a-f]{5,}$', ''
        foreach ($chave in "$($Servico.Name)\Parameters", $Servico.Name, "$modelo\Parameters", $modelo) {
            try { $dll = [Microsoft.Win32.Registry]::GetValue("$raiz\$chave", 'ServiceDll', $null) } catch { $dll = $null }
            if ($dll) { $dll = [Environment]::ExpandEnvironmentVariables($dll); break }
        }
    }
    [pscustomobject]@{ Linha = $linha; Exe = $exe; Dll = $dll }
}

# Números de versão e sufixos de sessão mudam em atualizações normais; por isso são ignorados na comparação.
function Get-TextoEstavel([string]$Texto) { ($Texto -replace '_[0-9a-f]{5,}$', '') -replace '\d+(\.\d+)+(-\d+)?', '*' }

function Get-EstadoServico($ArquivosAnteriores) {
    $cache = @{}
    foreach ($a in $ArquivosAnteriores) { if ($a) { $cache[$a.Caminho] = $a } }
    $arquivos = @{}
    $lista = @(Get-ListaServico)
    $n = 0
    $servicos = foreach ($s in $lista) {
        $n++
        Write-Progress -Activity 'Verificando serviços' -Status $s.DisplayName -PercentComplete (100 * $n / $lista.Count)
        $f = Get-ArquivoServico $s
        $alertas = @(); $pendencias = @()
        if (-not $f.Exe) { $pendencias += 'sem arquivo informado' }
        elseif ($f.Exe -match '\\svchost\.exe$' -and -not $f.Dll) { $pendencias += 'não foi possível ler qual DLL ele usa' }
        if ($f.Exe -match '\\(cmd|powershell|pwsh|wscript|cscript|mshta|rundll32|regsvr32)\.exe$') { $alertas += "executa comandos por meio de $(Split-Path $f.Exe -Leaf)" }
        $assinantes = @()
        foreach ($caminho in @($f.Exe, $f.Dll | Where-Object { $_ })) {
            if ($caminho -match '^[A-Z]:\\Users\\|\\Temp\\|\\\$Recycle\.Bin\\') { $alertas += "arquivo em local incomum: $caminho" }
            if (-not $arquivos.ContainsKey($caminho)) {
                $item = Get-Item -LiteralPath $caminho -Force -ErrorAction SilentlyContinue
                if (-not $item) { $pendencias += "arquivo não encontrado ou sem acesso: $caminho"; continue }
                $data = $item.LastWriteTimeUtc.ToString('o'); $antigo = $cache[$caminho]
                if ($antigo -and $antigo.Data -eq $data -and $antigo.Tamanho -eq $item.Length) { $arquivos[$caminho] = $antigo }
                else {
                    $g = Get-AuthenticodeSignature -LiteralPath $caminho -ErrorAction SilentlyContinue
                    $quem = if ($g.SignerCertificate) { $g.SignerCertificate.GetNameInfo('SimpleName', $false) } else { '' }
                    $arquivos[$caminho] = [pscustomobject]@{ Caminho = $caminho; Data = $data; Tamanho = $item.Length; Assinatura = "$($g.Status)"; Assinante = $quem }
                }
            }
            $a = $arquivos[$caminho]
            if ($a.Assinatura -ne 'Valid') { $alertas += "sem assinatura digital válida: $caminho" }
            $assinantes += $a.Assinante
        }
        [pscustomobject]@{
            Nome = $s.Name; Titulo = $s.DisplayName; Situacao = $s.State; Inicio = $s.StartMode; Arquivo = $(if ($f.Dll) { $f.Dll } else { $f.Exe })
            Chave = Get-TextoEstavel $s.Name
            Identidade = @((Get-TextoEstavel $f.Linha), (Get-TextoEstavel $f.Dll), "$($s.StartName)", ($assinantes -join '+')) -join '|'
            Assinante = ($assinantes | Where-Object { $_ } | Select-Object -Last 1); Alertas = $alertas; Pendencias = $pendencias
        }
    }
    Write-Progress -Activity 'Verificando serviços' -Completed
    [pscustomobject]@{ Servicos = @($servicos); Arquivos = @($arquivos.Values) }
}

function Save-Conhecido($Estado) {
    [pscustomobject]@{
        Data = (Get-Date).ToString('dd/MM/yyyy HH:mm')
        Servicos = @($Estado.Servicos | Select-Object Nome, Titulo, Chave, Identidade)
        Arquivos = @($Estado.Arquivos)
    } | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $ArquivoConhecidos -Encoding UTF8 -ErrorAction Stop
}

function Write-Servico($Servico) {
    $quem = if ($Servico.Assinante) { $Servico.Assinante } else { 'desconhecido' }
    Write-Host "  $($Servico.Titulo) [$($Servico.Nome)] - $($Servico.Situacao), início $($Servico.Inicio)"
    Write-Host "     Assinado por: $quem"
    Write-Host "     Arquivo: $($Servico.Arquivo)"
    Write-Host "     Avaliação: $((Get-Classe $Servico).Aviso)"
    foreach ($a in $Servico.Alertas) { Write-Host "     ATENÇÃO: $a" -ForegroundColor Yellow }
}

function Find-ServicoNovo {
    $script:Acionaveis = 0
    try {
        $antes = $null
        if (Test-Path -LiteralPath $ArquivoConhecidos) {
            try { $antes = Get-Content -LiteralPath $ArquivoConhecidos -Raw -Encoding UTF8 -ErrorAction Stop | ConvertFrom-Json }
            catch { Write-Host 'A lista anterior está danificada; uma nova será criada.' -ForegroundColor Yellow }
        }
        Write-Host "`nVerificando os serviços. Na primeira vez pode levar alguns minutos..."
        $agora = Get-EstadoServico $antes.Arquivos
        Write-Host "$($agora.Servicos.Count) serviços e $($agora.Arquivos.Count) arquivos analisados."

        $suspeitos = @($agora.Servicos | Where-Object { $_.Alertas.Count })
        if ($suspeitos.Count) {
            Write-Host "`nMerecem atenção ($($suspeitos.Count)):" -ForegroundColor Yellow
            foreach ($s in $suspeitos) { Write-Servico $s }
            Write-Host 'Um alerta não prova que é vírus. Pesquise o nome e faça uma verificação com o Defender antes de agir.'
        } else { Write-Host 'Nenhum serviço com sinal de alerta.' -ForegroundColor Green }

        $semLeitura = @($agora.Servicos | Where-Object { $_.Pendencias.Count })
        if ($semLeitura.Count) {
            Write-Host "`nNão puderam ser totalmente verificados ($($semLeitura.Count)):"
            foreach ($s in $semLeitura) { Write-Host "  $($s.Titulo) [$($s.Nome)]: $($s.Pendencias -join '; ')" }
        }

        $ativos = @($agora.Servicos | Where-Object { $_.Inicio -ne 'Disabled' })
        $dispensaveisAtivos = @($ativos | Where-Object { (Get-Classe $_).Tipo -eq 'dispensavel' })
        Write-Host "`nDispensáveis ainda ativos: $($dispensaveisAtivos.Count)."
        $script:Acionaveis = $dispensaveisAtivos.Count + @($ativos | Where-Object { (Get-Classe $_).Tipo -eq 'risco' }).Count
        if (-not $antes) {
            Save-Conhecido $agora
            Write-Host "`nLista inicial salva. Na próxima vez, o programa mostra o que surgiu ou mudou." -ForegroundColor Green
            return
        }
        $conhecidos = @{}
        foreach ($s in $antes.Servicos) { $conhecidos[$s.Chave] = @($conhecidos[$s.Chave]) + $s.Identidade }
        $novos = @($agora.Servicos | Where-Object { -not $conhecidos.ContainsKey($_.Chave) })
        $mudados = @($agora.Servicos | Where-Object { $conhecidos.ContainsKey($_.Chave) -and $_.Identidade -notin $conhecidos[$_.Chave] })
        $chavesAtuais = @($agora.Servicos | ForEach-Object { $_.Chave })
        $removidos = @($antes.Servicos | Where-Object { $_.Chave -notin $chavesAtuais })

        Write-Host "`nComparação com a lista de $($antes.Data):" -ForegroundColor Cyan
        if (-not ($novos.Count + $mudados.Count + $removidos.Count)) {
            Write-Host 'Nenhum serviço novo, alterado ou removido.' -ForegroundColor Green
            Save-Conhecido $agora
            return
        }
        $script:Acionaveis += @($novos | Where-Object { $_.Inicio -ne 'Disabled' -and (Get-Classe $_).Tipo -eq 'terceiro' }).Count
        if ($novos.Count) { Write-Host "Novos ($($novos.Count)):" -ForegroundColor Yellow; foreach ($s in $novos) { Write-Servico $s } }
        if ($mudados.Count) { Write-Host "Mudaram de arquivo, conta ou assinante ($($mudados.Count)):" -ForegroundColor Yellow; foreach ($s in $mudados) { Write-Servico $s } }
        if ($removidos.Count) { Write-Host "Removidos ($($removidos.Count)):"; foreach ($s in $removidos) { Write-Host "  $($s.Titulo) [$($s.Nome)]" } }
        if (Confirm-Acao "`nVocê reconhece essas mudanças? Com S, elas não aparecem como novidade na próxima vez") {
            Save-Conhecido $agora
            Write-Host 'Lista atualizada.' -ForegroundColor Green
        } else { Write-Host 'Lista mantida; as mudanças aparecerão de novo na próxima verificação.' }
    } catch { Write-Host "Não foi possível concluir a verificação: $($_.Exception.Message)" -ForegroundColor Red }
}

# ---- Firewall: portas abertas, backup, reset e restauração ----
$PastaFirewall = Join-Path $PSScriptRoot 'backup-firewall'
$PortasConhecidas = @{
    21 = 'FTP, transferência de arquivos sem criptografia'; 22 = 'SSH, acesso remoto'; 23 = 'Telnet, acesso remoto sem criptografia'
    135 = 'RPC do Windows'; 139 = 'compartilhamento de arquivos (NetBIOS)'; 445 = 'compartilhamento de arquivos (SMB)'
    1433 = 'banco de dados SQL Server'; 2179 = 'console das máquinas virtuais do Hyper-V'; 3306 = 'banco de dados MySQL'
    3389 = 'Área de Trabalho Remota'; 5432 = 'banco de dados PostgreSQL'; 5900 = 'VNC, acesso remoto'
    5985 = 'gerenciamento remoto (WinRM)'; 5986 = 'gerenciamento remoto (WinRM)'; 7680 = 'Otimização de Entrega do Windows Update'
}
$PortasSensiveis = 21, 22, 23, 135, 139, 445, 1433, 2179, 3306, 3389, 5432, 5900, 5985, 5986

function Invoke-Netsh([string[]]$Argumentos) {
    $saida = & netsh.exe @Argumentos
    if ($LASTEXITCODE) { throw "o Windows recusou a operação: $(($saida | Where-Object { $_ }) -join ' ')" }
}

function Get-PoliticaFirewall { New-Object -ComObject HNetCfg.FwPolicy2 -ErrorAction Stop }

function Get-NomePerfil([int]$Perfis) {
    $nomes = @(if ($Perfis -band 1) { 'Domínio' }; if ($Perfis -band 2) { 'Particular' }; if ($Perfis -band 4) { 'Público' })
    if ($nomes.Count -eq 3) { 'todos os perfis' } else { $nomes -join ' e ' }
}

# Traduz nomes guardados pelo Windows como "@arquivo.dll,-123".
function Get-NomeTraduzido([string]$Texto) {
    if (-not $Texto.StartsWith('@')) { return $Texto }
    if (-not ('OtimizadorTexto' -as [type])) {
        Add-Type -TypeDefinition 'using System.Runtime.InteropServices; using System.Text; public static class OtimizadorTexto { [DllImport("shlwapi.dll", CharSet = CharSet.Unicode)] public static extern int SHLoadIndirectString(string origem, StringBuilder destino, int tamanho, System.IntPtr reservado); }'
    }
    $destino = New-Object System.Text.StringBuilder 512
    if ([OtimizadorTexto]::SHLoadIndirectString($Texto, $destino, 512, [IntPtr]::Zero) -eq 0) { $destino.ToString() } else { $Texto }
}

# Regras de entrada ativas. Acao: 1 libera, 0 bloqueia. Protocolo: 6 TCP, 17 UDP, 256 qualquer.
# Lidas do Registro porque a interface do Windows não informa as restrições (Wi-Fi Direct, Teredo, aplicativo).
function ConvertFrom-RegraRegistro([string]$Texto) {
    $c = @{}
    foreach ($parte in $Texto -split '\|') {
        $chave, $valor = $parte -split '=', 2
        if ($null -ne $valor) { $c[$chave] = @($c[$chave] | Where-Object { $_ }) + $valor }
    }
    if ("$($c['Dir'])" -ne 'In' -or "$($c['Active'])" -ne 'TRUE') { return }
    $protocolo = if ($c['Protocol']) { [int]$c['Protocol'][0] } else { 256 }
    if ($protocolo -notin 6, 17, 256) { return }
    $perfis = 0
    foreach ($n in $c['Profile']) { if ($n) { $perfis = $perfis -bor @{ Domain = 1; Private = 2; Public = 4 }[$n] } }
    $portas = foreach ($k in $c.Keys | Where-Object { $_ -match '^LPort' }) { $c[$k] }
    $origem = foreach ($k in $c.Keys | Where-Object { $_ -match '^(RA|LA)\d|^RPort' }) { $c[$k] }
    [pscustomobject]@{
        Nome = "$($c['Name'])"; Acao = $(if ("$($c['Action'])" -eq 'Block') { 0 } else { 1 }); Protocolo = $protocolo; Portas = @($portas) -join ','
        Perfis = $(if ($perfis) { $perfis } else { 7 }); Programa = [Environment]::ExpandEnvironmentVariables("$($c['App'])"); Servico = "$($c['Svc'])"
        Origem = @($origem) -join ','; Pacote = "$($c['AppPkgId'])"; DoWindows = [bool]$c['EmbedCtxt']; Interface = @($c['IF'] | Where-Object { $_ })
        Condicional = [bool]@($c.Keys | Where-Object { $_ -match '^TTK|^LUAuth|^RMauth|^RUAuth|^Security' }).Count
    }
}

function Get-RegraEntrada {
    foreach ($chave in 'SYSTEM\CurrentControlSet\Services\SharedAccess\Parameters\FirewallPolicy\FirewallRules', 'SOFTWARE\Policies\Microsoft\WindowsFirewall\FirewallRules') {
        $k = [Microsoft.Win32.Registry]::LocalMachine.OpenSubKey($chave)
        if ($k) { foreach ($nome in $k.GetValueNames()) { ConvertFrom-RegraRegistro "$($k.GetValue($nome))" }; $k.Close() }
    }
}

function Test-PortaNaRegra([int]$Porta, [string]$Portas) {
    if ($Portas -in '', '*') { return $true }
    foreach ($p in $Portas -split ',') {
        $p = $p.Trim()
        if ($p -match '^\d+$') { if ($Porta -eq [int]$p) { return $true } }
        elseif ($p -match '^(\d+)-(\d+)$') { if ($Porta -ge [int]$Matches[1] -and $Porta -le [int]$Matches[2]) { return $true } }
        elseif ($p -eq 'RPC-EPMap') { if ($Porta -eq 135) { return $true } }
        elseif ($p -eq 'RPC') { if ($Porta -ge 49152) { return $true } }
    }
    $false
}

function Test-RegraNaEscuta($Regra, $Escuta) {
    if ($Regra.Protocolo -ne 256 -and $Regra.Protocolo -ne $Escuta.Protocolo) { return $false }
    if ($Regra.Pacote) { return $false }   # regra exclusiva de um aplicativo da Microsoft Store
    if (-not (Test-PortaNaRegra $Escuta.Porta $Regra.Portas)) { return $false }
    if ($Regra.Programa) {
        if ($Regra.Programa -eq 'System') { if ($Escuta.Processo -ne 4) { return $false } }
        elseif ($Escuta.Caminho) { if ($Regra.Programa -ne $Escuta.Caminho) { return $false } }
        elseif ([IO.Path]::GetFileNameWithoutExtension($Regra.Programa) -ne $Escuta.Programa) { return $false }
    }
    if ($Regra.Servico -eq '*') { return [bool]$Escuta.Servicos.Count }
    if ($Regra.Servico -and $Regra.Servico -notin $Escuta.Servicos) { return $false }
    $true
}

# Programas esperando conexões vindas de fora do PC (ignora os que só atendem o próprio computador).
function Get-Escuta {
    $processos = @{}; foreach ($p in Get-CimInstance Win32_Process) { $processos[[int]$p.ProcessId] = $p }
    $servicos = @{}
    foreach ($s in Get-CimInstance Win32_Service -Filter 'ProcessId<>0') { $servicos[[int]$s.ProcessId] = @($servicos[[int]$s.ProcessId] | Where-Object { $_ }) + $s.Name }
    $abertas = @(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue | Select-Object LocalAddress, LocalPort, OwningProcess, @{ n = 'Protocolo'; e = { 6 } }) +
               @(Get-NetUDPEndpoint -ErrorAction SilentlyContinue | Select-Object LocalAddress, LocalPort, OwningProcess, @{ n = 'Protocolo'; e = { 17 } })
    $abertas | Where-Object { $_.LocalAddress -notmatch '^127\.|^::1$' } | Sort-Object Protocolo, LocalPort, OwningProcess -Unique | ForEach-Object {
        $id = [int]$_.OwningProcess; $p = $processos[$id]
        [pscustomobject]@{
            Protocolo = $_.Protocolo; Porta = [int]$_.LocalPort; Processo = $id; Caminho = "$($p.ExecutablePath)"
            Programa = $(if ($p) { [IO.Path]::GetFileNameWithoutExtension($p.Name) } else { 'desconhecido' })
            Servicos = @($servicos[$id] | Where-Object { $_ })
        }
    }
}

# Cruza quem está escutando com as regras do perfil de rede em uso. $Redes: identificador da placa -> nome.
function Get-PortaAvaliada($Escutas, $Regras, [int]$PerfilAtivo, [bool]$FirewallLigado, [bool]$LiberaPorPadrao, $Redes = @{}) {
    $doPerfil = @($Regras | Where-Object {
        ($_.Perfis -band $PerfilAtivo) -and (-not $_.Interface.Count -or @($_.Interface | Where-Object { $Redes.ContainsKey($_) }).Count)
    })
    foreach ($e in $Escutas) {
        $todas = @($doPerfil | Where-Object { Test-RegraNaEscuta $_ $e })
        $aplicaveis = @($todas | Where-Object { -not $_.Condicional })
        $bloqueio = @($aplicaveis | Where-Object { $_.Acao -eq 0 -and $_.Origem -in '', '*' -and -not $_.Interface.Count })
        $libera = @($aplicaveis | Where-Object Acao -eq 1)
        $aberta = -not $FirewallLigado -or (-not $bloqueio.Count -and ($libera.Count -or $LiberaPorPadrao))
        $amplas = @($libera | Where-Object { $_.Origem -in '', '*' -and -not $_.Interface.Count })
        $alcance = 'de qualquer endereço'
        if ($FirewallLigado -and -not $LiberaPorPadrao -and -not $amplas.Count) {
            $semOrigem = @($libera | Where-Object { $_.Origem -in '', '*' })
            $alcance = if ($semOrigem.Count) { "só pela rede $(($semOrigem.Interface | Where-Object { $Redes.ContainsKey($_) } | ForEach-Object { $Redes[$_] } | Select-Object -Unique) -join ', ')" } else { 'só de endereços permitidos' }
        }
        $motivo = if (-not $FirewallLigado) { 'firewall desligado' } elseif ($libera.Count) { ($libera | ForEach-Object { Get-NomeTraduzido $_.Nome } | Select-Object -Unique -First 2) -join '; ' } else { 'liberada por padrão' }
        [pscustomobject]@{ Escuta = $e; Aberta = $aberta; Alcance = $alcance; Motivo = $motivo
            Condicional = -not $aberta -and -not $bloqueio.Count -and @($todas | Where-Object { $_.Condicional -and $_.Acao -eq 1 }).Count }
    }
}

function Show-SituacaoFirewall {
    $fw = Get-PoliticaFirewall
    foreach ($perfil in 1, 2, 4) {
        $ligado = $fw.FirewallEnabled($perfil)
        $emUso = if ($fw.CurrentProfileTypes -band $perfil) { ' (em uso agora)' } else { '' }
        $entrada = if ($fw.DefaultInboundAction($perfil) -eq 1) { 'LIBERA' } else { 'bloqueia' }
        $texto = if ($ligado) { "ligado, $entrada conexões de entrada sem regra" } else { 'DESLIGADO' }
        $cor = if (-not $ligado -or $entrada -eq 'LIBERA') { 'Red' } else { 'Green' }
        Write-Host "  $(Get-NomePerfil $perfil)${emUso}: $texto" -ForegroundColor $cor
    }
}

function Show-PortaAberta {
    Write-Host "`nVerificando programas e regras do firewall..."
    $fw = Get-PoliticaFirewall
    $perfil = [int]$fw.CurrentProfileTypes
    $emUso = @(1, 2, 4 | Where-Object { $perfil -band $_ })
    # Com mais de um perfil em uso, considera o menos protegido.
    $ligado = -not @($emUso | Where-Object { -not $fw.FirewallEnabled($_) }).Count
    $padrao = [bool]@($emUso | Where-Object { $fw.DefaultInboundAction($_) -eq 1 }).Count
    if ($ligado -and -not @($emUso | Where-Object { -not $fw.BlockAllInboundTraffic($_) }).Count) {
        Write-Host 'O firewall está bloqueando todas as conexões de entrada. Nenhuma porta aberta.' -ForegroundColor Green
        return
    }
    $redes = @{}
    foreach ($a in Get-NetAdapter -IncludeHidden -ErrorAction SilentlyContinue) { $redes["$($a.InterfaceGuid)"] = $a.Name }
    $avaliadas = @(Get-PortaAvaliada @(Get-Escuta) @(Get-RegraEntrada) $perfil $ligado $padrao $redes)
    $abertas = @($avaliadas | Where-Object Aberta)
    Write-Host "`nPORTAS ABERTAS no perfil $(Get-NomePerfil $perfil) ($($abertas.Count)):" -ForegroundColor Cyan
    Write-Host 'Há um programa esperando conexão e o firewall deixa passar.'
    foreach ($a in $abertas) {
        $e = $a.Escuta
        $sensivel = $e.Protocolo -eq 6 -and $e.Porta -in $PortasSensiveis
        $quem = if ($e.Servicos.Count) { "$($e.Programa) [$($e.Servicos -join ', ')]" } else { $e.Programa }
        Write-Host ("  {0} {1,-5} {2} - {3}" -f $(if ($e.Protocolo -eq 6) { 'TCP' } else { 'UDP' }), $e.Porta, $quem, $a.Alcance) -ForegroundColor $(if ($sensivel) { 'Yellow' } else { 'Gray' })
        if ($e.Protocolo -eq 6 -and $PortasConhecidas[$e.Porta]) { Write-Host "       Uso: $($PortasConhecidas[$e.Porta])$(if ($sensivel) { ' - ATENÇÃO: confira se você precisa dela' })" }
        Write-Host "       Regra: $($a.Motivo)" -ForegroundColor DarkGray
    }
    $barradas = @($avaliadas | Where-Object { -not $_.Aberta -and $_.Escuta.Protocolo -eq 6 })
    Write-Host "`nBLOQUEADAS pelo firewall, com programa esperando conexão (TCP, $($barradas.Count)):" -ForegroundColor Cyan
    if ($barradas.Count) { Write-Host "  $(($barradas | ForEach-Object { "$($_.Escuta.Porta) ($($_.Escuta.Programa))" }) -join ', ')" }
    $especiais = @($barradas | Where-Object Condicional)
    if ($especiais.Count) { Write-Host "  Dessas, $(($especiais | ForEach-Object { $_.Escuta.Porta }) -join ', ') só abrem em conexões especiais, como Wi-Fi Direct ou Teredo." }
    Write-Host "`nAberta aqui significa acessível pela sua rede. Para ser acessada pela internet, o roteador também precisa liberar."
}

function Show-RegraPrograma {
    $todas = @(Get-RegraEntrada | Where-Object { $_.Acao -eq 1 -and -not $_.DoWindows })
    $doHyperV = @($todas | Where-Object { $_.Nome -like 'HNS Container Networking*' })
    $regras = @($todas | Where-Object { $_.Nome -notlike 'HNS Container Networking*' } | Sort-Object Nome, Programa, Protocolo, Portas, Perfis -Unique)
    Write-Host "`nLiberações criadas por programas ou manualmente ($($regras.Count)):" -ForegroundColor Cyan
    foreach ($r in $regras) {
        $protocolo = @{ 6 = 'TCP'; 17 = 'UDP'; 256 = 'qualquer protocolo' }[[int]$r.Protocolo]
        $portas = if ($r.Portas -in '', '*') { 'todas as portas' } else { "portas $($r.Portas)" }
        Write-Host "  $(Get-NomeTraduzido $r.Nome): $protocolo, $portas, $(Get-NomePerfil $r.Perfis)"
        if ($r.Programa) { Write-Host "       $($r.Programa)" -ForegroundColor DarkGray }
        if ($r.Programa -match '^[A-Z]:\\' -and -not (Test-Path -LiteralPath $r.Programa)) { Write-Host '       SOBRA: o programa não foi encontrado; a regra pode ser desnecessária.' -ForegroundColor Yellow }
        elseif (-not $r.Programa -and -not $r.Pacote -and -not $r.Servico) { Write-Host '       ATENÇÃO: vale para qualquer programa do PC.' -ForegroundColor Yellow }
    }
    if ($doHyperV.Count) { Write-Host "  Além dessas, há $($doHyperV.Count) regras da rede interna do Hyper-V, criadas pelo Windows." }
}

function Save-Firewall {
    if (-not (Test-Path -LiteralPath $PastaFirewall)) { New-Item -ItemType Directory -Path $PastaFirewall -ErrorAction Stop | Out-Null }
    $arquivo = Join-Path $PastaFirewall ('firewall-{0:yyyy-MM-dd_HH-mm-ss-fff}.wfw' -f (Get-Date))
    Invoke-Netsh 'advfirewall', 'export', $arquivo
    if (-not (Test-Path -LiteralPath $arquivo) -or -not (Get-Item -LiteralPath $arquivo).Length) { throw 'o backup não foi criado.' }
    Write-Host "Backup salvo: $arquivo" -ForegroundColor Green
}

function Reset-Firewall {
    Write-Host "`nO reset volta o firewall ao padrão do Windows:" -ForegroundColor Yellow
    Write-Host '  - apaga as regras criadas por você e por programas, inclusive os bloqueios;'
    Write-Host '  - programas podem pedir permissão de rede de novo;'
    Write-Host '  - as máquinas virtuais do Hyper-V podem ficar sem rede até você reiniciar o PC.'
    Write-Host 'Um backup é salvo antes. Se o backup falhar, o reset não é feito.'
    if ((Read-Host 'Para continuar, digite RESETAR') -cne 'RESETAR') { Write-Host 'Cancelado. Nada foi alterado.'; return }
    Save-Firewall
    Invoke-Netsh 'advfirewall', 'reset'
    Write-Host 'Firewall resetado. Reinicie o PC quando puder.' -ForegroundColor Green
}

function Restore-Firewall {
    $backups = @(Get-ChildItem -LiteralPath $PastaFirewall -Filter *.wfw -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
    if (-not $backups.Count) { Write-Host "`nNão há backup do firewall."; return }
    Write-Host "`nBackups, do mais novo para o mais antigo:"
    for ($i = 0; $i -lt $backups.Count; $i++) { Write-Host ('{0,3}. {1}' -f ($i + 1), $backups[$i].Name) }
    $escolha = (Read-Host 'Número do backup a restaurar ou 0 para voltar').Trim()
    if ($escolha -in '0', '') { return }
    $item = @(Select-PorNumero $escolha $backups)
    if ($item.Count -ne 1) { return }
    if (-not (Confirm-Acao "Trocar todas as regras atuais pelas de $($item[0].Name)?")) { return }
    Save-Firewall
    Invoke-Netsh 'advfirewall', 'import', $item[0].FullName
    Write-Host 'Regras restauradas.' -ForegroundColor Green
}

function Show-MenuFirewall {
    while ($true) {
        Write-Host "`n--- Firewall ---" -ForegroundColor Cyan
        try { Show-SituacaoFirewall } catch { Write-Host "  Não foi possível ler a situação: $($_.Exception.Message)" -ForegroundColor Red }
        Write-Host "`n  1. Verificar portas abertas"
        Write-Host '  2. Ver liberações criadas por programas'
        Write-Host '  3. Salvar backup das regras'
        Write-Host '  4. Restaurar um backup'
        Write-Host '  5. Resetar o firewall (salva backup antes)'
        Write-Host '  0. Voltar'
        try {
            switch ((Read-Host 'Escolha').Trim()) {
                '1' { Show-PortaAberta }
                '2' { Show-RegraPrograma }
                '3' { Save-Firewall }
                '4' { Restore-Firewall }
                '5' { Reset-Firewall }
                '0' { return }
                default { Write-Host 'Opção inválida.' }
            }
        } catch { Write-Host "Não concluído: $($_.Exception.Message)" -ForegroundColor Red }
    }
}

function Start-ComoAdmin([string]$Tarefa) {
    $argumentos = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Acao $Tarefa"
    try { Start-Process powershell.exe -Verb RunAs -ArgumentList $argumentos -Wait -ErrorAction Stop }
    catch { Write-Host 'Tarefa não iniciada: a permissão de administrador foi recusada.' -ForegroundColor Yellow }
}

if ($SoCarregar) { return }

if ($Acao) {
    switch ($Acao) {
        'limpeza'     { Clear-Temporario (Join-Path $env:SystemRoot 'Temp'); Clear-CacheUpdate }
        'ssd'         { Optimize-Ssd }
        'componentes' { Clear-Componentes }
        'servicos'    { Show-MenuServico }
        'firewall'    { Show-MenuFirewall }
        default      { Write-Host "Tarefa desconhecida: $Acao" }
    }
    Read-Host "`nPressione Enter para fechar" | Out-Null
    return
}

while ($true) {
    Write-Host "`n======= OTIMIZADOR DO WINDOWS v$Versao =======" -ForegroundColor Cyan
    Write-Host ' 1. Ver diagnóstico (não altera nada)'
    Write-Host ' 2. Limpar arquivos temporários'
    Write-Host ' 3. Limpar temporários do Windows e cache do Update [admin]'
    Write-Host ' 4. Esvaziar a Lixeira'
    Write-Host ' 5. Programas que abrem com o Windows'
    Write-Host ' 6. Ativar modo desempenho'
    Write-Host ' 7. Desfazer modo desempenho'
    Write-Host ' 8. Otimizar SSDs (TRIM) [admin]'
    Write-Host ' 9. Limpar componentes antigos do Windows [admin]'
    Write-Host '10. Desativar ou reativar serviços dispensáveis e com risco [admin]'
    Write-Host '11. Detectar e verificar serviços novos (não altera serviços)'
    Write-Host '12. Firewall: portas abertas, backup e reset [admin]'
    Write-Host ' 0. Sair'
    switch (Read-Host 'Escolha') {
        '1' { Show-Diagnostico }
        '2' { Clear-Temporario (Join-Path $env:LOCALAPPDATA 'Temp') }
        '3' { Start-ComoAdmin 'limpeza' }
        '4' { Clear-Lixeira }
        '5' { Show-Inicializacao }
        '6' { Enable-ModoDesempenho }
        '7' { Undo-ModoDesempenho }
        '8' { Start-ComoAdmin 'ssd' }
        '9' { Start-ComoAdmin 'componentes' }
        '10' { Start-ComoAdmin 'servicos' }
        '11' {
            Find-ServicoNovo
            if ($script:Acionaveis -and (Confirm-Acao "`nHá $script:Acionaveis serviços que podem ser desativados. Abrir a tela para escolher?")) { Start-ComoAdmin 'servicos' }
        }
        '12' { Start-ComoAdmin 'firewall' }
        '0' { exit }
        default { Write-Host 'Opção inválida.' }
    }
}
