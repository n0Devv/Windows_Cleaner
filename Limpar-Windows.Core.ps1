#Requires -Version 5.1
<#
    Núcleo compartilhado de limpeza do Windows.
    Usado por Limpar-Windows.ps1 (terminal) e Limpar-Windows-GUI.ps1 (interface).

    Não execute este arquivo diretamente: ele só define funções.
#>
param(
    [scriptblock]$OnLog
)

$ErrorActionPreference = 'SilentlyContinue'

$script:OnLog   = $OnLog
$script:LogFile = $null

# ----------------------------------------------------------------------------
# Utilidades
# ----------------------------------------------------------------------------

function Write-Log {
    param([string]$Mensagem, [string]$Cor = 'Gray')
    if ($script:LogFile) {
        Add-Content -LiteralPath $script:LogFile -Encoding UTF8 `
            -Value ("[{0}] {1}" -f (Get-Date -Format 'HH:mm:ss'), $Mensagem)
    }
    if ($script:OnLog) { & $script:OnLog $Mensagem $Cor }
}

function Format-Tamanho {
    param([int64]$Bytes)
    if ($Bytes -ge 1GB) { return ("{0:N2} GB" -f ($Bytes / 1GB)) }
    if ($Bytes -ge 1MB) { return ("{0:N1} MB" -f ($Bytes / 1MB)) }
    if ($Bytes -ge 1KB) { return ("{0:N0} KB" -f ($Bytes / 1KB)) }
    return ("{0} B" -f $Bytes)
}

function Get-Tamanho {
    param([string]$Caminho)
    if ([string]::IsNullOrWhiteSpace($Caminho)) { return [int64]0 }
    $item = Get-Item -LiteralPath $Caminho -Force -ErrorAction SilentlyContinue
    if ($null -eq $item) { return [int64]0 }
    if (-not $item.PSIsContainer) { return [int64]$item.Length }
    $soma = (Get-ChildItem -LiteralPath $Caminho -Recurse -File -Force -ErrorAction SilentlyContinue |
             Measure-Object -Property Length -Sum).Sum
    if ($null -eq $soma) { return [int64]0 }
    return [int64]$soma
}

function Get-TamanhoVarios {
    param([string[]]$Caminhos)
    [int64]$total = 0
    foreach ($c in $Caminhos) { $total += Get-Tamanho $c }
    return $total
}

function Clear-Pasta {
    <# Apaga o conteúdo de uma pasta respeitando idade mínima.
       Retorna bytes liberados, itens removidos e itens bloqueados. #>
    param(
        [string[]]$Caminhos,
        [int]$Dias = 0,
        [switch]$Simular
    )
    $res = [pscustomobject]@{ Bytes = [int64]0; Itens = 0; Bloqueados = 0 }
    $limite = (Get-Date).AddDays(-[math]::Abs($Dias))

    foreach ($caminho in $Caminhos) {
        if (-not (Test-Path -LiteralPath $caminho)) { continue }
        foreach ($item in (Get-ChildItem -LiteralPath $caminho -Force -ErrorAction SilentlyContinue)) {
            if ($Dias -gt 0 -and $item.LastWriteTime -gt $limite) { continue }
            $tamanho = Get-Tamanho $item.FullName
            if ($Simular) {
                $res.Bytes += $tamanho
                $res.Itens++
                continue
            }
            try {
                Remove-Item -LiteralPath $item.FullName -Recurse -Force -ErrorAction Stop
                $res.Bytes += $tamanho
                $res.Itens++
            } catch {
                $res.Bloqueados++
            }
        }
    }
    return $res
}

function Get-TamanhoLixeira {
    try {
        $shell = New-Object -ComObject Shell.Application
        $lixeira = $shell.Namespace(10)
        [int64]$total = 0
        foreach ($i in $lixeira.Items()) {
            $tam = $i.ExtendedProperty('System.Size')
            if ($tam) { $total += [int64]$tam }
        }
        return $total
    } catch { return [int64]0 }
}

function Get-PastasFirefoxCache {
    $perfis = @()
    foreach ($base in @("$env:LOCALAPPDATA\Mozilla\Firefox\Profiles",
                        "$env:APPDATA\Mozilla\Firefox\Profiles")) {
        if (Test-Path -LiteralPath $base) {
            $perfis += (Get-ChildItem -LiteralPath $base -Directory -Force).FullName
        }
    }
    $saida = @()
    foreach ($p in $perfis) {
        foreach ($sub in @('cache2', 'startupCache', 'shader-cache', 'jumpListCache')) {
            $alvo = Join-Path $p $sub
            if (Test-Path -LiteralPath $alvo) { $saida += $alvo }
        }
    }
    return $saida
}

function Get-PastasNavegadorCache {
    $saida = @()
    foreach ($navegador in @("$env:LOCALAPPDATA\Google\Chrome\User Data",
                             "$env:LOCALAPPDATA\Microsoft\Edge\User Data",
                             "$env:LOCALAPPDATA\BraveSoftware\Brave-Browser\User Data")) {
        if (-not (Test-Path -LiteralPath $navegador)) { continue }
        foreach ($perfil in (Get-ChildItem -LiteralPath $navegador -Directory -Force |
                             Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' })) {
            foreach ($sub in @('Cache', 'Code Cache', 'GPUCache', 'Service Worker\CacheStorage')) {
                $alvo = Join-Path $perfil.FullName $sub
                if (Test-Path -LiteralPath $alvo) { $saida += $alvo }
            }
        }
    }
    return $saida
}

function Get-EspacoLivre {
    param([string]$Drive = 'C:')
    $disco = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$Drive'" -ErrorAction SilentlyContinue
    if ($null -eq $disco) { return [int64]0 }
    return [int64]$disco.FreeSpace
}

function Get-Disco {
    param([string]$Drive = 'C:')
    return Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$Drive'" -ErrorAction SilentlyContinue
}

# ----------------------------------------------------------------------------
# Categorias
# ----------------------------------------------------------------------------

$Def = [ordered]@{
    'Temp' = @{
        Titulo   = 'Arquivos temporários'
        Admin    = $false
        Detalhe  = '%TEMP% e C:\Windows\Temp (mantém arquivos de hoje)'
        Padrao   = $true
        Impacto  = 'baixo'
        OQueE    = 'Programas e o próprio Windows gravam arquivos de trabalho em %TEMP% e C:\Windows\Temp: instaladores extraem arquivos ali e editores criam cópias temporárias. Não é local de documentos.'
        SeApagar = 'Nada essencial se perde: são arquivos descartáveis. Programas abertos recriam o que precisam e os arquivos em uso são ignorados. Um instalador aberto no momento pode falhar, por isso o script mantém os arquivos de hoje.'
    }
    'Lixeira' = @{
        Titulo   = 'Esvaziar a lixeira'
        Admin    = $false
        Detalhe  = 'Itens já excluídos em todas as unidades'
        Padrao   = $true
        Impacto  = 'irreversível'
        OQueE    = 'Pasta especial do Windows onde ficam os itens que você excluiu, separados por unidade, até serem restaurados ou removidos definitivamente.'
        SeApagar = 'Os itens vão embora de vez e não podem ser restaurados pela Lixeira. É a única categoria sem volta; em caso de dúvida, restaure o que precisa antes de confirmar.'
    }
    'Miniaturas' = @{
        Titulo   = 'Cache de miniaturas e ícones'
        Admin    = $false
        Detalhe  = 'Parcial se o Explorer estiver aberto'
        Padrao   = $true
        Impacto  = 'baixo'
        OQueE    = 'Arquivos thumbcache_*.db e iconcache_*.db onde o Explorer guarda miniaturas de imagens, vídeos e PDFs e os ícones dos programas, para exibir tudo mais rápido.'
        SeApagar = 'O Explorer recria esse cache sob demanda: nas primeiras vezes as miniaturas podem demorar um instante para aparecer. Nenhum arquivo, foto ou documento seu é afetado.'
    }
    'Relatorios' = @{
        Titulo   = 'Relatórios de erro e crash dumps'
        Admin    = $false
        Detalhe  = 'WER e CrashDumps'
        Padrao   = $true
        Impacto  = 'baixo'
        OQueE    = 'Relatórios do Windows Error Reporting (WER) e despejos de memória (crash dumps) criados quando um programa ou driver trava, usados para diagnosticar a falha.'
        SeApagar = 'Você perde o histórico técnico de travamentos antigos; o Windows continua registrando novos. Não afeta o sistema, os programas nem seus arquivos.'
    }
    'Update' = @{
        Titulo   = 'Cache do Windows Update'
        Admin    = $true
        Detalhe  = 'Paralisa o serviço, apaga e religa'
        Padrao   = $true
        Impacto  = 'baixo'
        OQueE    = 'C:\Windows\SoftwareDistribution\Download guarda os pacotes que o Windows Update baixou antes de instalar. É só a área de download, não as atualizações já instaladas.'
        SeApagar = 'As atualizações já aplicadas continuam no sistema; o Windows baixa de novo o que ainda precisar. Se houver download em andamento, ele recomeça. O script para e religa o serviço automaticamente.'
    }
    'Delivery' = @{
        Titulo   = 'Cache do Delivery Optimization'
        Admin    = $true
        Detalhe  = 'Restos de atualizações P2P'
        Padrao   = $true
        Impacto  = 'baixo'
        OQueE    = 'Cache do Delivery Optimization, o serviço que compartilha atualizações entre PCs da rede e da internet para economizar banda.'
        SeApagar = 'Remove restos de pacotes já aplicados e o Windows recria quando precisar. Programas instalados não são afetados; no máximo outros PCs baixam novamente pela internet.'
    }
    'CacheNavegador' = @{
        Titulo   = 'Cache de navegadores'
        Admin    = $false
        Detalhe  = 'Chrome/Edge/Firefox (feche os navegadores)'
        Padrao   = $false
        Impacto  = 'baixo'
        OQueE    = 'Cópias locais de imagens, scripts, fontes e páginas (cache HTTP) que Chrome, Edge, Brave e Firefox guardam para carregar sites mais rápido. Não inclui favoritos, histórico nem senhas.'
        SeApagar = 'Os primeiros acessos ficam um pouco mais lentos porque tudo é baixado de novo. Em alguns sites pode ser preciso entrar de novo. Favoritos, senhas, histórico e abas salvas permanecem.'
    }
    'DISM' = @{
        Titulo   = 'Componentes antigos do Windows (WinSxS)'
        Admin    = $true
        Detalhe  = 'Lento. Impede desinstalar updates antigos'
        Padrao   = $false
        Impacto  = 'médio'
        OQueE    = 'WinSxS é o armazém de componentes do Windows. Guarda versões de arquivos do sistema usadas por atualizações e reparos, e cresce porque mantém versões antigas para permitir desinstalar updates.'
        SeApagar = 'A limpeza remove versões antigas e impede desinstalar atualizações já instaladas. O Windows e os programas continuam funcionando, mas não dá para reverter um update. Leva de 5 a 30 minutos e o ganho real costuma ser 1 a 4 GB, não o tamanho total da pasta.'
    }
    'Hibernacao' = @{
        Titulo   = 'Desligar a hibernação'
        Admin    = $true
        Detalhe  = 'Apaga hiberfil.sys; perde hibernar e iniciar rápido'
        Padrao   = $false
        Impacto  = 'reversível'
        OQueE    = 'O arquivo hiberfil.sys guarda uma cópia da memória RAM, usada para hibernar o PC e para o Iniciar Rápido (fast startup) do Windows.'
        SeApagar = 'Libera aproximadamente o tamanho da sua RAM (6,4 GB aqui), mas desativa Hibernar e o Iniciar Rápido; desligar passa a ser completo e ligar pode demorar um pouco mais. Dá para reativar com "powercfg /hibernate on".'
    }
}

function Get-CategoriaTamanho {
    param([string]$Nome)
    switch ($Nome) {
        'Temp' {
            return (Get-TamanhoVarios @($env:TEMP, 'C:\Windows\Temp'))
        }
        'Lixeira' {
            return (Get-TamanhoLixeira)
        }
        'Miniaturas' {
            $pasta = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Explorer'
            [int64]$t = 0
            if (Test-Path -LiteralPath $pasta) {
                foreach ($f in (Get-ChildItem -LiteralPath $pasta -File -Force |
                                Where-Object { $_.Name -like 'thumbcache*' -or $_.Name -like 'iconcache*' })) {
                    $t += $f.Length
                }
            }
            return $t
        }
        'Relatorios' {
            return (Get-TamanhoVarios @(
                'C:\ProgramData\Microsoft\Windows\WER',
                "$env:LOCALAPPDATA\Microsoft\Windows\WER",
                "$env:LOCALAPPDATA\CrashDumps"
            ))
        }
        'Update' {
            return (Get-Tamanho 'C:\Windows\SoftwareDistribution\Download')
        }
        'Delivery' {
            return (Get-TamanhoVarios @(
                'C:\Windows\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization',
                'C:\Windows\SoftwareDistribution\DeliveryOptimization'
            ))
        }
        'CacheNavegador' {
            return (Get-TamanhoVarios ((Get-PastasFirefoxCache) + (Get-PastasNavegadorCache)))
        }
        'DISM' {
            return (Get-Tamanho 'C:\Windows\WinSxS')
        }
        'Hibernacao' {
            return (Get-Tamanho 'C:\hiberfil.sys')
        }
        default { return [int64]0 }
    }
}

# ----------------------------------------------------------------------------
# Limpeza
# ----------------------------------------------------------------------------

function Invoke-LimpezaCategoria {
    param(
        [string]$Nome,
        [int]$DiasMinimos = 1
    )

    $antes = Get-CategoriaTamanho $Nome
    $liberado = [int64]0
    $obs = ''

    switch ($Nome) {

        'Temp' {
            $r = Clear-Pasta -Caminhos @($env:TEMP, 'C:\Windows\Temp') -Dias $DiasMinimos
            $liberado = $r.Bytes
            if ($r.Bloqueados -gt 0) { $obs = "$($r.Bloqueados) item(ns) em uso, mantidos" }
        }

        'Lixeira' {
            $antes = Get-TamanhoLixeira
            Clear-RecycleBin -Force -ErrorAction SilentlyContinue
            $liberado = $antes
        }

        'Miniaturas' {
            # Sem matar o Explorer: apaga o que não está bloqueado. O restante
            # sai no próximo logon. Evita reiniciar o Explorer como admin.
            $pasta = Join-Path $env:LOCALAPPDATA 'Microsoft\Windows\Explorer'
            if (Test-Path -LiteralPath $pasta) {
                $arquivos = Get-ChildItem -LiteralPath $pasta -File -Force |
                            Where-Object { $_.Name -like 'thumbcache*' -or $_.Name -like 'iconcache*' }
                $bloqueados = 0
                foreach ($f in $arquivos) {
                    try {
                        $tam = $f.Length
                        Remove-Item -LiteralPath $f.FullName -Force -ErrorAction Stop
                        $liberado += $tam
                    } catch { $bloqueados++ }
                }
                if ($bloqueados -gt 0) {
                    $obs = "$bloqueados em uso; saem no próximo logon"
                }
            }
        }

        'Relatorios' {
            $r = Clear-Pasta -Caminhos @(
                'C:\ProgramData\Microsoft\Windows\WER',
                "$env:LOCALAPPDATA\Microsoft\Windows\WER",
                "$env:LOCALAPPDATA\CrashDumps"
            ) -Dias 0
            $liberado = $r.Bytes
        }

        'Update' {
            Write-Log '  Parando serviços do Windows Update...' 'DarkGray'
            foreach ($svc in @('wuauserv', 'bits', 'dosvc')) {
                Stop-Service -Name $svc -Force -ErrorAction SilentlyContinue
            }
            Start-Sleep -Milliseconds 800
            $r = Clear-Pasta -Caminhos @(
                'C:\Windows\SoftwareDistribution\Download',
                'C:\Windows\SoftwareDistribution\PostRebootEventCache.V2'
            ) -Dias 0
            $liberado = $r.Bytes
            foreach ($svc in @('wuauserv', 'bits', 'dosvc')) {
                Start-Service -Name $svc -ErrorAction SilentlyContinue
            }
            if ($r.Bloqueados -gt 0) { $obs = "$($r.Bloqueados) item(ns) em uso" }
        }

        'Delivery' {
            Stop-Service -Name dosvc -Force -ErrorAction SilentlyContinue
            $r = Clear-Pasta -Caminhos @(
                'C:\Windows\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization',
                'C:\Windows\SoftwareDistribution\DeliveryOptimization'
            ) -Dias 0
            $liberado = $r.Bytes
            Start-Service -Name dosvc -ErrorAction SilentlyContinue
        }

        'CacheNavegador' {
            $r = Clear-Pasta -Caminhos ((Get-PastasFirefoxCache) + (Get-PastasNavegadorCache)) -Dias 0
            $liberado = $r.Bytes
            if ($r.Bloqueados -gt 0) {
                $obs = "$($r.Bloqueados) bloqueado(s): feche os navegadores"
            }
        }

        'DISM' {
            Write-Log '  Executando DISM (pode levar de 5 a 30 minutos)...' 'Yellow'
            $saida = & Dism.exe /Online /Cleanup-Image /StartComponentCleanup /ResetBase 2>&1
            if ($script:LogFile) {
                $saida | Add-Content -LiteralPath $script:LogFile -Encoding UTF8
            }
            $liberado = [math]::Max(0, $antes - (Get-Tamanho 'C:\Windows\WinSxS'))
            $obs = 'ganho real costuma ser menor que o WinSxS'
        }

        'Hibernacao' {
            & powercfg.exe /hibernate off 2>&1 | Out-Null
            if ($script:LogFile) {
                Add-Content -LiteralPath $script:LogFile -Encoding UTF8 `
                    -Value ("powercfg /hibernate off (exit {0})" -f $LASTEXITCODE)
            }
            $liberado = $antes
            $obs = 'hibernar e iniciar rápido desativados'
        }
    }

    $mensagem = ("  {0,-44} {1,10}" -f $Def[$Nome].Titulo, (Format-Tamanho $liberado))
    if ($obs) { $mensagem += "  ($obs)" }
    Write-Log $mensagem 'Green'
    return $liberado
}

# ----------------------------------------------------------------------------
# Programas instalados e histórico de uso
# ----------------------------------------------------------------------------

function Get-ProgramasInstalados {
    $chaves = @(
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )

    $vistos = New-Object 'System.Collections.Generic.HashSet[string]'
    $saida = @()

    foreach ($chave in $chaves) {
        foreach ($item in (Get-ItemProperty -Path $chave -ErrorAction SilentlyContinue)) {
            if ([string]::IsNullOrWhiteSpace($item.DisplayName)) { continue }
            if ($item.SystemComponent -eq 1) { continue }
            if ($item.ParentKeyName) { continue }
            if ($item.ReleaseType -in @('Update', 'Hotfix', 'Security Update')) { continue }

            $nome = $item.DisplayName.Trim()
            $versao = $item.DisplayVersion
            $cmd = $item.UninstallString
            if ([string]::IsNullOrWhiteSpace($cmd)) { $cmd = $item.QuietUninstallString }
            $assinatura = ("{0}|{1}|{2}" -f $nome, $versao, $cmd)
            if (-not $vistos.Add($assinatura)) { continue }

            $componente = $nome -match '(?i)(redistributable|runtime|driver|physx|directx|visual c\+\+|\.net framework|update for|hotfix|service pack|epic online services|microsoft gameinput|python launcher|reference assemblies)'

            $data = $null
            if ($item.InstallDate -match '^\d{8}$') {
                try { $data = [datetime]::ParseExact($item.InstallDate, 'yyyyMMdd', $null) } catch { }
            }

            $tamanho = [int64]0
            if ($item.EstimatedSize) {
                try { $tamanho = [int64]$item.EstimatedSize * 1KB } catch { }
            }

            $saida += [pscustomobject]@{
                Nome                = $nome
                Editor              = $item.Publisher
                Versao              = $versao
                Tamanho             = $tamanho
                InstaladoEm         = $data
                Local               = $item.InstallLocation
                Icone               = $item.DisplayIcon
                Desinstalar         = $item.UninstallString
                DesinstalarSilencioso = $item.QuietUninstallString
                Componente          = $componente
                Chave               = ($item.PSPath -replace '^.*Registry::', '')
            }
        }
    }

    return $saida
}

function ConvertFrom-Rot13 {
    param([string]$Texto)
    $chars = $Texto.ToCharArray()
    for ($i = 0; $i -lt $chars.Length; $i++) {
        $c = [int]$chars[$i]
        if ($c -ge 65 -and $c -le 90) {
            $chars[$i] = [char](65 + (($c - 65 + 13) % 26))
        } elseif ($c -ge 97 -and $c -le 122) {
            $chars[$i] = [char](97 + (($c - 97 + 13) % 26))
        }
    }
    return -join $chars
}

function Get-UsoProgramas {
    <# Lê o UserAssist do Explorer: último uso e contagem de execuções
       de tudo o que foi aberto pelo Explorer/Iniciar. #>
    $resultado = @{}
    $base = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\UserAssist'
    if (-not (Test-Path -LiteralPath $base)) { return $resultado }

    foreach ($sub in (Get-ChildItem -LiteralPath $base -ErrorAction SilentlyContinue)) {
        $count = Join-Path $sub.PSPath 'Count'
        $props = Get-ItemProperty -LiteralPath $count -ErrorAction SilentlyContinue
        if (-not $props) { continue }

        foreach ($prop in $props.PSObject.Properties) {
            if ($prop.Name -like 'PS*') { continue }
            $dados = $prop.Value
            if ($dados -isnot [byte[]] -or $dados.Length -lt 68) { continue }

            $texto = ConvertFrom-Rot13 $prop.Name
            if ($texto -notmatch '^[A-Za-z]:\\' -and $texto -notmatch '!App$') { continue }

            $execucoes = [BitConverter]::ToUInt32($dados, 4)
            $ultimo = $null
            try {
                $filetime = [BitConverter]::ToInt64($dados, 60)
                if ($filetime -gt 0) { $ultimo = [DateTime]::FromFileTime($filetime) }
            } catch { }

            $chave = $texto.ToLowerInvariant()
            $atual = $resultado[$chave]
            if (-not $atual -or ($ultimo -and (-not $atual.UltimoUso -or $ultimo -gt $atual.UltimoUso))) {
                $resultado[$chave] = [pscustomobject]@{
                    Caminho   = $texto
                    Execucoes = $execucoes
                    UltimoUso = $ultimo
                }
            }
        }
    }

    return $resultado
}

function Get-ContagemUso {
    <# Contagem de uso registrada pelo menu Iniciar (AppSwitched/AppLaunch).
       Não tem data, mas indica que o app foi usado e quantas vezes. #>
    $resultado = @{}
    $mapaPastas = @{
        '{6D809377-6AF0-444B-8957-A3773F02200E}' = [Environment]::GetFolderPath('ProgramFiles')
        '{7C5A40EF-A0FB-4BFC-874A-C0F2E0B9FA8E}' = [Environment]::GetFolderPath('ProgramFilesX86')
        '{F38BF404-1D43-42F2-9305-67DE0B28FC23}' = $env:WINDIR
    }

    foreach ($nomeChave in @('AppSwitched', 'AppLaunch')) {
        $chave = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Explorer\FeatureUsage\$nomeChave"
        $props = Get-ItemProperty -LiteralPath $chave -ErrorAction SilentlyContinue
        if (-not $props) { continue }

        foreach ($prop in $props.PSObject.Properties) {
            if ($prop.Name -like 'PS*') { continue }

            $caminho = $prop.Name
            foreach ($guid in $mapaPastas.Keys) {
                if ($mapaPastas[$guid]) {
                    $caminho = $caminho -replace [regex]::Escape($guid), $mapaPastas[$guid]
                }
            }

            $usos = 0
            try { $usos = [int]$prop.Value } catch { continue }
            if ($usos -le 0) { continue }

            $k = $caminho.ToLowerInvariant()
            if (-not $resultado.ContainsKey($k) -or $usos -gt $resultado[$k].Usos) {
                $resultado[$k] = [pscustomobject]@{ Caminho = $caminho; Usos = $usos }
            }
        }
    }

    return $resultado
}

function Get-ProgramasComUso {
    <# Estimativa de uso combinando:
       1) UserAssist do Explorer: data do último lançamento;
       2) FeatureUsage AppSwitched/AppLaunch: contagem de usos.
       Não há telemetria confiável por programa no Windows; "sem registro"
       significa apenas que nenhuma das fontes viu o programa. #>
    $programas = @(Get-ProgramasInstalados)
    $historico = @((Get-UsoProgramas).Values)
    $contagens = @((Get-ContagemUso).Values)

    foreach ($p in $programas) {
        $local = ($p.Local + '').Trim().Trim('"').TrimEnd('\')
        $icone = (($p.Icone + '').Trim().Trim('"')) -replace ',\s*\d+$', ''

        $prefixo = ''
        if ($local.Length -ge 7) { $prefixo = $local.ToLowerInvariant() + '\' }
        $iconeMin = $icone.ToLowerInvariant()

        $ultimo = $null
        foreach ($e in $historico) {
            if (-not $e.UltimoUso) { continue }
            $c = $e.Caminho.ToLowerInvariant()
            if (($prefixo -and $c.StartsWith($prefixo)) -or ($iconeMin -and $c -eq $iconeMin)) {
                if ($null -eq $ultimo -or $e.UltimoUso -gt $ultimo) { $ultimo = $e.UltimoUso }
            }
        }

        $usos = 0
        foreach ($c in $contagens) {
            $caminho = $c.Caminho.ToLowerInvariant()
            if (($prefixo -and $caminho.StartsWith($prefixo)) -or ($iconeMin -and $caminho -eq $iconeMin)) {
                if ($c.Usos -gt $usos) { $usos = $c.Usos }
            }
        }

        $p | Add-Member -NotePropertyName UltimoUso -NotePropertyValue $ultimo -Force
        $p | Add-Member -NotePropertyName Usos -NotePropertyValue $usos -Force

        $p
    }
}

function Format-Idade {
    param($Data)
    if (-not $Data) { return 'sem dados' }
    $dias = [int]((Get-Date) - $Data).TotalDays
    if ($dias -le 0) { return 'hoje' }
    if ($dias -eq 1) { return 'ontem' }
    if ($dias -lt 30) { return "há $dias dias" }
    if ($dias -lt 365) {
        $meses = [int][math]::Round($dias / 30)
        if ($meses -le 1) { return 'há 1 mês' }
        return "há $meses meses"
    }
    $anos = [int][math]::Round($dias / 365)
    if ($anos -le 1) { return 'há 1 ano' }
    return "há $anos anos"
}

function Uninstall-Programa {
    <# Abre o desinstalador oficial do programa e espera terminar.
       Nunca usa modo silencioso: o usuário vê e confirma cada janela. #>
    param($Programa)

    $cmd = $Programa.Desinstalar
    if ([string]::IsNullOrWhiteSpace($cmd)) { $cmd = $Programa.DesinstalarSilencioso }
    if ([string]::IsNullOrWhiteSpace($cmd)) {
        throw 'Este programa não registrou um comando de desinstalação.'
    }

    # MsiExec /I{GUID} abre manutenção; /X vai direto à desinstalação
    if ($cmd -match '(?i)^\s*msiexec(\.exe)?\s+/I\{') {
        $cmd = $cmd -replace '(?i)/I(\{)', '/X$1'
    }

    Write-Log ("  Comando: {0}" -f $cmd) 'DarkGray'
    $processo = Start-Process -FilePath 'cmd.exe' -ArgumentList '/c', $cmd `
        -Wait -WindowStyle Hidden -PassThru
    if ($processo -and $processo.ExitCode -ne 0) {
        Write-Log ("  Desinstalador encerrou com código {0}." -f $processo.ExitCode) 'Yellow'
    }
}

# ----------------------------------------------------------------------------
# Caches de programas
# ----------------------------------------------------------------------------

function Testa-ProcessoAtivo {
    param([string]$Padrao)
    if ([string]::IsNullOrWhiteSpace($Padrao)) { return $false }
    return [bool](Get-Process -ErrorAction SilentlyContinue |
                  Where-Object { $_.ProcessName -match $Padrao })
}

function Get-CachesProgramas {
    <# Caches conhecidos e seguros de programas. Devolve apenas pastas de cache;
       documentos, projetos, saves e modelos ficam de fora. #>
    param([int]$MinimoMB = 20)

    $minimo = [int64]$MinimoMB * 1MB

    $regras = @(
        @{ App = 'JetBrains'; Processo = '^(idea|pycharm|goland|webstorm|rider|clion|datagrip|phpstorm|rustrover)'
           Tipo = 'Cache'; Padroes = @(
                "$env:LOCALAPPDATA\JetBrains\*\caches",
                "$env:LOCALAPPDATA\JetBrains\*\jcef_cache") }
        @{ App = 'JetBrains'; Processo = '^(idea|pycharm|goland|webstorm|rider|clion|datagrip|phpstorm|rustrover)'
           Tipo = 'Índices'; Padroes = @("$env:LOCALAPPDATA\JetBrains\*\index") }
        @{ App = 'JetBrains'; Processo = '^(idea|pycharm|goland|webstorm|rider|clion|datagrip|phpstorm|rustrover)'
           Tipo = 'Logs'; Padroes = @("$env:LOCALAPPDATA\JetBrains\*\log") }
        @{ App = 'npm'; Processo = '^node$'; Tipo = 'Pacotes'
           Padroes = @("$env:LOCALAPPDATA\npm-cache\_cacache",
                       "$env:LOCALAPPDATA\npm-cache\_npx",
                       "$env:LOCALAPPDATA\npm-cache\_prebuilds") }
        @{ App = 'uv'; Processo = '^uv$'; Tipo = 'Pacotes'
           Padroes = @("$env:LOCALAPPDATA\uv\cache") }
        @{ App = 'pip'; Processo = '^python'; Tipo = 'Pacotes'
           Padroes = @("$env:LOCALAPPDATA\pip\Cache") }
        @{ App = 'Bun'; Processo = '^bun$'; Tipo = 'Pacotes'
           Padroes = @("$env:USERPROFILE\.bun\install\cache") }
        @{ App = 'Gradle'; Processo = '^java$'; Tipo = 'Build'
           Padroes = @("$env:USERPROFILE\.gradle\caches") }
        @{ App = 'Steam'; Processo = '^steam$'; Tipo = 'Cache web'
           Padroes = @("$env:LOCALAPPDATA\Steam\htmlcache") }
        @{ App = 'NVIDIA'; Processo = ''; Tipo = 'Shaders'
           Padroes = @("$env:LOCALAPPDATA\NVIDIA\DXCache", "$env:LOCALAPPDATA\NVIDIA\GLCache") }
        @{ App = 'DirectX'; Processo = ''; Tipo = 'Shaders'
           Padroes = @("$env:LOCALAPPDATA\D3DSCache") }
        @{ App = 'Adobe'; Processo = ''; Tipo = 'Mídia'
           Padroes = @("$env:APPDATA\Adobe\Common\Media Cache",
                       "$env:APPDATA\Adobe\Common\Media Cache Files") }
        @{ App = 'CapCut'; Processo = '^CapCut$'; Tipo = 'Cache'
           Padroes = @("$env:LOCALAPPDATA\CapCut\User Data\Cache") }
    )

    $vistos = New-Object 'System.Collections.Generic.HashSet[string]'
    $ativos = @{}
    $saida = @()

    foreach ($regra in $regras) {
        $emUso = $false
        if ($regra.Processo) {
            if (-not $ativos.ContainsKey($regra.Processo)) {
                $ativos[$regra.Processo] = Testa-ProcessoAtivo $regra.Processo
            }
            $emUso = $ativos[$regra.Processo]
        }

        foreach ($padrao in $regra.Padroes) {
            foreach ($item in (Get-Item -Path $padrao -Force -ErrorAction SilentlyContinue)) {
                if (-not $item.PSIsContainer) { continue }
                if (-not $vistos.Add($item.FullName.ToLowerInvariant())) { continue }

                $tam = Get-Tamanho $item.FullName
                if ($tam -lt $minimo) { continue }

                $saida += [pscustomobject]@{
                    Aplicativo = $regra.App
                    Caminho    = $item.FullName
                    Bytes      = $tam
                    Tipo       = $regra.Tipo
                    EmUso      = $emUso
                }
            }
        }
    }

    # Caches genéricos de apps Electron/Chromium (Cache, Code Cache, GPUCache...)
    $excluir = @('microsoft', 'packages', 'google', 'mozilla', 'bravesoftware',
                 'temp', 'nvidia', 'nvidia corporation', 'adobe', 'capcut', 'jetbrains')

    $raizes = @(
        @{ Raiz = $env:APPDATA; Padroes = @(
            '*\Cache', '*\Code Cache', '*\GPUCache', '*\CachedData',
            '*\Partitions\*\Cache', '*\Partitions\*\Code Cache', '*\Partitions\*\GPUCache') }
        @{ Raiz = $env:LOCALAPPDATA; Padroes = @(
            '*\Cache', '*\Code Cache', '*\GPUCache', '*\CachedData') }
    )

    foreach ($r in $raizes) {
        if (-not $r.Raiz) { continue }
        foreach ($p in $r.Padroes) {
            $padrao = Join-Path $r.Raiz $p
            foreach ($item in (Get-Item -Path $padrao -Force -ErrorAction SilentlyContinue)) {
                if (-not $item.PSIsContainer) { continue }

                $rel = $item.FullName.Substring($r.Raiz.Length + 1)
                $app = ($rel -split '\\')[0]
                if ($excluir -contains $app.ToLowerInvariant()) { continue }
                if (-not $vistos.Add($item.FullName.ToLowerInvariant())) { continue }

                $tam = Get-Tamanho $item.FullName
                if ($tam -lt $minimo) { continue }

                $saida += [pscustomobject]@{
                    Aplicativo = $app
                    Caminho    = $item.FullName
                    Bytes      = $tam
                    Tipo       = 'Cache do app'
                    EmUso      = $false
                }
            }
        }
    }

    return $saida
}

function Clear-CachePrograma {
    <# Limpa apenas o conteúdo de uma pasta de cache reconhecida.
       A pasta em si permanece e o programa a recria. #>
    param([string]$Caminho)

    $vazio = [pscustomobject]@{ Bytes = [int64]0; Itens = 0; Bloqueados = 0 }
    if (-not (Test-Path -LiteralPath $Caminho)) { return $vazio }

    $item = Get-Item -LiteralPath $Caminho -Force -ErrorAction Stop
    if (-not $item.PSIsContainer) { throw 'Não é uma pasta de cache.' }
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'É um link simbólico ou junção; não limpo por segurança.'
    }

    $validos = @('Cache', 'cache', 'Code Cache', 'GPUCache', 'CachedData', 'CacheStorage',
                 'caches', 'index', 'jcef_cache', 'log', '_cacache', '_npx', '_prebuilds',
                 'htmlcache', 'DXCache', 'GLCache', 'D3DSCache', 'Media Cache', 'Media Cache Files')
    if ($validos -notcontains $item.Name) {
        throw ("Pasta não reconhecida como cache: {0}" -f $item.Name)
    }

    $permitidas = @($env:APPDATA, $env:LOCALAPPDATA, $env:USERPROFILE)
    $dentro = $false
    foreach ($raiz in $permitidas) {
        if ($Caminho.StartsWith(($raiz.TrimEnd('\') + '\'), [StringComparison]::OrdinalIgnoreCase)) {
            $dentro = $true
            break
        }
    }
    if (-not $dentro) { throw 'Caminho fora das pastas de cache conhecidas.' }

    return (Clear-Pasta -Caminhos @($Caminho) -Dias 0)
}

# ----------------------------------------------------------------------------
# Visão do AppData
# ----------------------------------------------------------------------------

function Get-AppDataResumo {
    <# Tamanho das pastas de topo em AppData\Local, Roaming e LocalLow.
       Apenas leitura: ajuda a ver onde o espaço está. #>
    param([int]$MinimoMB = 25)

    $minimo = [int64]$MinimoMB * 1MB

    $referencia = New-Object 'System.Collections.Generic.HashSet[string]'
    foreach ($p in @(Get-ProgramasInstalados)) {
        foreach ($texto in @($p.Nome, $p.Editor)) {
            foreach ($t in (Get-PalavrasChave $texto)) { [void]$referencia.Add($t) }
        }
    }
    foreach ($app in (Get-AppxPackage -ErrorAction SilentlyContinue)) {
        foreach ($t in (Get-PalavrasChave $app.Name)) { [void]$referencia.Add($t) }
    }
    $refTokens = @($referencia)

    $raizes = @(
        @{ Nome = 'Local';    Caminho = $env:LOCALAPPDATA }
        @{ Nome = 'Roaming';  Caminho = $env:APPDATA }
        @{ Nome = 'LocalLow'; Caminho = (Join-Path $env:USERPROFILE 'AppData\LocalLow') }
    )

    $saida = @()

    foreach ($raiz in $raizes) {
        if ([string]::IsNullOrWhiteSpace($raiz.Caminho)) { continue }
        if (-not (Test-Path -LiteralPath $raiz.Caminho)) { continue }

        foreach ($pasta in (Get-ChildItem -LiteralPath $raiz.Caminho -Directory -Force -ErrorAction SilentlyContinue)) {
            if ($pasta.Name -in @('Temp', 'CrashDumps')) { continue }

            $info = Get-TamanhoEIdade $pasta.FullName
            if ($info.Bytes -lt $minimo) { continue }

            $tokens = @(Get-PalavrasChave $pasta.Name)
            $identificado = $false

            foreach ($t in $tokens) {
                if ($referencia.Contains($t)) { $identificado = $true; break }
            }
            if (-not $identificado) {
                foreach ($t in $tokens) {
                    if ($t.Length -lt 4) { continue }
                    foreach ($r in $refTokens) {
                        if ($r.Length -ge 4 -and ($r.StartsWith($t) -or $t.StartsWith($r))) {
                            $identificado = $true
                            break
                        }
                    }
                    if ($identificado) { break }
                }
            }

            $rotulo = ''
            if ($pasta.Name -eq 'Packages') { $rotulo = 'apps da Store' }
            elseif ($pasta.Name -eq 'Programs') { $rotulo = 'programas instalados' }
            elseif ($pasta.Name -eq 'Microsoft') { $rotulo = 'dados do Windows' }
            elseif (-not $identificado) { $rotulo = 'sem app identificado' }

            $saida += [pscustomobject]@{
                Nome            = $pasta.Name
                Caminho         = $pasta.FullName
                Raiz            = $raiz.Nome
                Bytes           = $info.Bytes
                UltimaAlteracao = $info.Ultima
                Rotulo          = $rotulo
                AppIdentificado = $identificado
            }
        }
    }

    return $saida
}

function Get-AppDataConteudo {
    <# Pastas e arquivos grandes dentro de uma pasta do AppData. #>
    param([string]$Caminho, [int]$MinimoMB = 1)

    $minimo = [int64]$MinimoMB * 1MB
    $saida = @()

    foreach ($dir in (Get-ChildItem -LiteralPath $Caminho -Directory -Force -ErrorAction SilentlyContinue)) {
        if ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }
        $info = Get-TamanhoEIdade $dir.FullName
        if ($info.Bytes -lt $minimo) { continue }
        $saida += [pscustomobject]@{
            Nome = $dir.Name; Caminho = $dir.FullName; Bytes = $info.Bytes
            Tipo = 'Pasta'; UltimaAlteracao = $info.Ultima
        }
    }

    foreach ($f in (Get-ChildItem -LiteralPath $Caminho -File -Force -ErrorAction SilentlyContinue)) {
        if ($f.Length -lt $minimo) { continue }
        $saida += [pscustomobject]@{
            Nome = $f.Name; Caminho = $f.FullName; Bytes = $f.Length
            Tipo = 'Arquivo'; UltimaAlteracao = $f.LastWriteTime
        }
    }

    return $saida
}

# ----------------------------------------------------------------------------
# Possíveis restos de programas desinstalados
# ----------------------------------------------------------------------------

function Get-PalavrasChave {
    param([string]$Texto)
    if ([string]::IsNullOrWhiteSpace($Texto)) { return @() }

    $limpo = $Texto.ToLowerInvariant() -replace '[^a-z0-9]+', ' '
    $genericas = @(
        'the', 'and', 'for', 'pro', 'plus', 'app', 'apps', 'program', 'programs',
        'data', 'local', 'roaming', 'common', 'files', 'corporation', 'corp',
        'inc', 'ltd', 'llc', 'gmbh', 'sa', 'software', 'systems', 'system',
        'technologies', 'technology', 'company', 'limited', 'version', 'setup',
        'update', 'updater', 'cache', 'temp', 'microsoft', 'windows', 'desktop',
        'client', 'service', 'services', 'driver', 'drivers', 'runtime',
        'x86', 'x64', 'bin', 'lib', 'resources'
    )

    return @($limpo -split '\s+' | Where-Object { $_.Length -ge 3 -and $genericas -notcontains $_ })
}

function Get-TamanhoEIdade {
    param([string]$Caminho)
    [int64]$bytes = 0
    $ultima = $null
    foreach ($f in (Get-ChildItem -LiteralPath $Caminho -Recurse -File -Force -ErrorAction SilentlyContinue)) {
        $bytes += $f.Length
        if ($null -eq $ultima -or $f.LastWriteTime -gt $ultima) { $ultima = $f.LastWriteTime }
    }
    return [pscustomobject]@{ Bytes = $bytes; Ultima = $ultima }
}

function Get-RestosProgramas {
    <# Pastas em locais de instalação que não correspondem a nenhum programa
       instalado, estão sem alteração há N dias e passam do tamanho mínimo.
       É uma heurística: o resultado é candidato, não certeza. #>
    param(
        [int]$DiasMinimos = 7,
        [int]$MinimoMB = 5,
        [scriptblock]$AoAnalisar
    )

    $programas = @(Get-ProgramasInstalados)

    $referencia = New-Object 'System.Collections.Generic.HashSet[string]'
    $locais = @()

    foreach ($p in $programas) {
        $textos = @($p.Nome, $p.Editor)
        if ($p.Local) { $textos += (Split-Path -Leaf ($p.Local.TrimEnd('\'))) }

        foreach ($texto in $textos) {
            foreach ($t in (Get-PalavrasChave $texto)) { [void]$referencia.Add($t) }
        }

        if ($p.Local) { $locais += $p.Local.Trim().Trim('"').TrimEnd('\').ToLowerInvariant() }

        if ($p.Icone) {
            $ico = ($p.Icone.Trim().Trim('"')) -replace ',\s*\d+$', ''
            if ($ico -match '\.(exe|ico)$') {
                $dir = Split-Path -Parent $ico
                if ($dir) { $locais += $dir.ToLowerInvariant() }
            }
        }

        if ($p.Desinstalar) {
            $cmd = $p.Desinstalar.Trim()
            $exe = ''
            if ($cmd.StartsWith('"')) { $exe = ($cmd -split '"')[1] }
            else { $exe = ($cmd -split '\s+')[0] }
            if ($exe -match '^[A-Za-z]:\\' -and (Test-Path -LiteralPath $exe)) {
                $locais += (Split-Path -Parent $exe).ToLowerInvariant()
            }
        }
    }

    # Apps da Store também são "programas instalados" para efeito de referência
    foreach ($app in (Get-AppxPackage -ErrorAction SilentlyContinue)) {
        foreach ($texto in @($app.Name, $app.PublisherDisplayName)) {
            foreach ($t in (Get-PalavrasChave $texto)) { [void]$referencia.Add($t) }
        }
    }

    # Pastas usadas por serviços e por "App Paths" não são restos
    foreach ($svc in (Get-ChildItem 'HKLM:\SYSTEM\CurrentControlSet\Services' -ErrorAction SilentlyContinue)) {
        $ip = (Get-ItemProperty -LiteralPath $svc.PSPath -Name ImagePath -ErrorAction SilentlyContinue).ImagePath
        if ([string]::IsNullOrWhiteSpace($ip)) { continue }
        $caminhoSvc = $ip.Trim()
        if ($caminhoSvc.StartsWith('"')) { $caminhoSvc = ($caminhoSvc -split '"')[1] }
        else { $caminhoSvc = ($caminhoSvc -split '\s+')[0] }
        $caminhoSvc = $caminhoSvc -replace '^\\\?\?\\', '' -replace '^[\\/]?SystemRoot\\', "$env:SystemRoot\"
        if ($caminhoSvc -match '^[A-Za-z]:\\') {
            $locais += (Split-Path -Parent $caminhoSvc).ToLowerInvariant()
        }
    }

    foreach ($base in @(
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\App Paths',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\App Paths',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\App Paths')) {
        foreach ($chave in (Get-ChildItem -LiteralPath $base -ErrorAction SilentlyContinue)) {
            $valor = (Get-ItemProperty -LiteralPath $chave.PSPath -ErrorAction SilentlyContinue).'(default)'
            if ($valor) {
                $dir = Split-Path -Parent ($valor.Trim().Trim('"'))
                if ($dir) { $locais += $dir.ToLowerInvariant() }
            }
        }
    }

    $protegidos = @(
        'microsoft', 'windows', 'windowsapps', 'common', 'package', 'packages',
        'temp', 'modifiablewindowsapps', 'program', 'programs', 'shared',
        'defender', 'internet', 'explorer', 'edge', 'onedrive', 'outlook',
        'reference', 'assemblies', 'dotnet', 'npm', 'nuget', 'msbuild'
    )

    $raizes = @(
        'C:\Program Files',
        'C:\Program Files (x86)',
        'C:\ProgramData',
        "$env:LOCALAPPDATA",
        "$env:APPDATA",
        "$env:LOCALAPPDATA\Programs"
    )

    $limite = (Get-Date).AddDays(-[math]::Abs($DiasMinimos))
    $minimo = [int64]$MinimoMB * 1MB
    $vistos = New-Object 'System.Collections.Generic.HashSet[string]'

    foreach ($raiz in $raizes) {
        if (-not (Test-Path -LiteralPath $raiz)) { continue }

        $origem = if ($raiz -match 'AppData') { 'Dados do aplicativo' } else { 'Pasta de instalação' }

        foreach ($pasta in (Get-ChildItem -LiteralPath $raiz -Directory -Force -ErrorAction SilentlyContinue)) {
            if ($pasta.Attributes -band [IO.FileAttributes]::ReparsePoint) { continue }

            $caminhoMin = $pasta.FullName.TrimEnd('\').ToLowerInvariant()
            if (-not $vistos.Add($caminhoMin)) { continue }

            $tokens = @(Get-PalavrasChave $pasta.Name)
            if ($tokens.Count -eq 0) { continue }
            if (@($tokens | Where-Object { $protegidos -contains $_ }).Count -gt 0) { continue }

            $temReferencia = $false
            foreach ($t in $tokens) {
                if ($referencia.Contains($t)) { $temReferencia = $true; break }
            }
            if (-not $temReferencia) {
                foreach ($t in $tokens) {
                    if ($t.Length -lt 4) { continue }
                    foreach ($r in $referencia) {
                        if ($r.Length -ge 4 -and ($r.StartsWith($t) -or $t.StartsWith($r))) {
                            $temReferencia = $true
                            break
                        }
                    }
                    if ($temReferencia) { break }
                }
            }
            if ($temReferencia) { continue }

            $relacionado = $false
            foreach ($local in $locais) {
                if ($local -eq $caminhoMin -or
                    $local.StartsWith($caminhoMin + '\') -or
                    $caminhoMin.StartsWith($local + '\')) {
                    $relacionado = $true
                    break
                }
            }
            if ($relacionado) { continue }

            # Pré-filtro barato: pasta alterada recentemente não é candidata
            if ($pasta.LastWriteTime -gt $limite) { continue }

            if ($AoAnalisar) { & $AoAnalisar $pasta.FullName }

            $info = Get-TamanhoEIdade $pasta.FullName
            if ($info.Bytes -lt $minimo) { continue }
            if ($info.Ultima -and $info.Ultima -gt $limite) { continue }

            [pscustomobject]@{
                Nome            = $pasta.Name
                Caminho         = $pasta.FullName
                Bytes           = $info.Bytes
                UltimaAlteracao = $info.Ultima
                Origem          = $origem
                Motivo          = 'Nenhum programa instalado corresponde a este nome'
            }
        }
    }
}

function Remove-Resto {
    <# Envia uma pasta para a Lixeira (reversível). Nunca apaga em definitivo. #>
    param([string]$Caminho)

    if (-not (Test-Path -LiteralPath $Caminho)) { return $true }

    $completo = (Resolve-Path -LiteralPath $Caminho).Path.TrimEnd('\')

    if ($completo -match '^[A-Za-z]:\\?$') {
        throw 'É a raiz de uma unidade; não removo.'
    }

    $permitidas = @(
        'C:\Program Files\',
        'C:\Program Files (x86)\',
        'C:\ProgramData\',
        ($env:LOCALAPPDATA + '\'),
        ($env:APPDATA + '\')
    )
    $dentro = $false
    foreach ($raiz in $permitidas) {
        if ($completo.StartsWith($raiz, [StringComparison]::OrdinalIgnoreCase)) { $dentro = $true; break }
    }
    if (-not $dentro) {
        throw 'Caminho fora das pastas de programas; não removo por segurança.'
    }

    $item = Get-Item -LiteralPath $completo -Force -ErrorAction Stop
    if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
        throw 'É um link simbólico ou junção; não removo por segurança.'
    }

    $nome = Split-Path -Leaf $completo
    $nomesProibidos = @('Temp', 'Packages', 'Microsoft', 'Programs', 'Windows',
                        'Common Files', 'Package Cache', 'ModifiableWindowsApps')
    if ($nomesProibidos -contains $nome) {
        throw ("Pasta essencial ({0}); não removo por segurança." -f $nome)
    }

    Add-Type -AssemblyName Microsoft.VisualBasic -ErrorAction Stop
    [Microsoft.VisualBasic.FileIO.FileSystem]::DeleteDirectory(
        $completo,
        [Microsoft.VisualBasic.FileIO.UIOption]::OnlyErrorDialogs,
        [Microsoft.VisualBasic.FileIO.RecycleOption]::SendToRecycleBin)

    return $true
}
