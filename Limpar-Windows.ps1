#Requires -Version 5.1
<#
.SYNOPSIS
    Analisa o disco e libera espaço no Windows de forma segura.
    Por padrão NÃO apaga nada: apenas mede e relata.

.DESCRIPTION
    Sem -Executar, o script só mostra quanto cada categoria ocupa e onde estão
    as pastas grandes do seu perfil. Com -Executar, limpa apenas as categorias
    escolhidas, registrando tudo em um log.

    A lógica fica em Limpar-Windows.Core.ps1, compartilhada com a versão GUI.

.PARAMETER Executar
    Aplica a limpeza. Sem este switch nada é apagado.

.PARAMETER Categorias
    Quais limpar. Padrão: Temp, Lixeira, Miniaturas, Relatorios, Update, Delivery.
    Disponíveis: Temp, Lixeira, Miniaturas, Relatorios, Update, Delivery,
                 CacheNavegador, DISM, Hibernacao.

.PARAMETER Pesados
    Inclui DISM (WinSxS) e Hibernação na lista.

.PARAMETER DiasMinimos
    Idade mínima (em dias) dos arquivos temporários a remover. Padrão: 1.

.PARAMETER Sim
    Não pede confirmação antes de executar.

.PARAMETER Rapido
    Pula a varredura das pastas pessoais (mais rápido).

.PARAMETER ListarApps
    Gera um CSV com os programas instalados para você revisar o que não usa.

.PARAMETER Explicar
    Mostra o que cada categoria é no sistema e o que acontece se for apagada.
    Não limpa nada. Combine com -Categorias para explicar só algumas.

.PARAMETER Programas
    Lista os programas instalados com uma estimativa de último uso.
    Não desinstala nada: use a interface visual para isso.

.PARAMETER Restos
    Lista pastas que não correspondem a nenhum programa instalado.
    Não remove nada: use a interface visual para isso.

.PARAMETER Caches
    Lista caches de programas conhecidos que ocupam espaço.
    Não apaga nada: use a interface visual para isso.

.PARAMETER AppData
    Lista as pastas que ocupam mais espaço em AppData (Local, Roaming e LocalLow).
    Não apaga nada: use a interface visual para explorar e as abas Caches/Restos para limpar.

.PARAMETER DiasRestos
    Idade mínima, em dias, para uma pasta ser considerada resto. Padrão: 7.

.EXAMPLE
    .\Limpar-Windows.ps1
    Somente analisa e mostra quanto dá para liberar.

.EXAMPLE
    .\Limpar-Windows.ps1 -Programas
    Mostra programas instalados e o último uso estimado.

.EXAMPLE
    .\Limpar-Windows.ps1 -Restos
    Procura pastas órfãs deixadas por programas desinstalados.

.EXAMPLE
    .\Limpar-Windows.ps1 -Caches
    Mostra caches de programas que ocupam espaço.

.EXAMPLE
    .\Limpar-Windows.ps1 -AppData
    Mostra as pastas que ocupam mais espaço no AppData.

.EXAMPLE
    .\Limpar-Windows.ps1 -Explicar
    Explica cada categoria e o impacto de removê-la.

.EXAMPLE
    .\Limpar-Windows.ps1 -Executar
    Limpa as categorias seguras, pedindo confirmação.

.EXAMPLE
    .\Limpar-Windows.ps1 -Executar -Categorias Temp,Lixeira -Sim
    Limpa temp e lixeira sem perguntar.

.EXAMPLE
    .\Limpar-Windows.ps1 -ListarApps
    Gera programas-instalados.csv na pasta do script.

.NOTES
    Requer PowerShell 5.1+. Update, DISM e Hibernação precisam de admin.
    Interface visual: .\Limpar-Windows-GUI.ps1 (ou duplo clique em Limpar-Windows.cmd).
#>
[CmdletBinding()]
param(
    [switch]$Executar,
    [string[]]$Categorias,
    [switch]$Pesados,
    [int]$DiasMinimos = 1,
    [switch]$Sim,
    [switch]$Rapido,
    [switch]$ListarApps,
    [switch]$Explicar,
    [switch]$Programas,
    [switch]$Restos,
    [switch]$Caches,
    [switch]$AppData,
    [int]$DiasRestos = 7
)

$ErrorActionPreference = 'SilentlyContinue'
$ProgressPreference    = 'SilentlyContinue'

# Garante acentos corretos também quando a saída é redirecionada
try { [Console]::OutputEncoding = [System.Text.Encoding]::UTF8 } catch { }

$script:BaseDir   = if ($PSScriptRoot) { $PSScriptRoot } else { $env:TEMP }
$script:LogFile   = Join-Path $script:BaseDir ("limpeza-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
$script:EhAdmin   = ([Security.Principal.WindowsPrincipal] `
                      [Security.Principal.WindowsIdentity]::GetCurrent()
                    ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

# Carrega o núcleo compartilhado com a GUI
. (Join-Path $script:BaseDir 'Limpar-Windows.Core.ps1') -OnLog {
    param($Mensagem, $Cor)
    Write-Host $Mensagem -ForegroundColor $Cor
}

# Aceita "Lixeira,Temp" tanto no PowerShell quanto em -File/cmd
if ($Categorias) {
    $Categorias = @($Categorias | ForEach-Object { $_ -split ',' } |
                    ForEach-Object { $_.Trim() } | Where-Object { $_ })
}

# ----------------------------------------------------------------------------
# Saída no terminal
# ----------------------------------------------------------------------------

function Write-Titulo {
    param([string]$Texto)
    Write-Host ''
    Write-Host ('=' * 72) -ForegroundColor DarkCyan
    Write-Host ("  $Texto") -ForegroundColor Cyan
    Write-Host ('=' * 72) -ForegroundColor DarkCyan
}

function Write-Paragrapho {
    param(
        [string]$Texto,
        [string]$Prefixo = '    ',
        [int]$Largura = 96
    )
    $linha = ''
    foreach ($palavra in ($Texto -split '\s+')) {
        if (-not $palavra) { continue }
        if ($linha.Length -eq 0) {
            $linha = $palavra
        } elseif (($linha.Length + $palavra.Length + 1) -gt $Largura) {
            Write-Host ($Prefixo + $linha)
            $linha = $palavra
        } else {
            $linha += ' ' + $palavra
        }
    }
    if ($linha) { Write-Host ($Prefixo + $linha) }
}

function Show-Espaco {
    Write-Titulo 'Espaço em disco'
    Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | ForEach-Object {
        $livre = [math]::Round($_.FreeSpace / 1GB, 1)
        $total = [math]::Round($_.Size / 1GB, 1)
        $uso   = [math]::Round(100 * ($_.Size - $_.FreeSpace) / $_.Size, 1)
        $cor   = if ($uso -ge 90) { 'Red' } elseif ($uso -ge 75) { 'Yellow' } else { 'Green' }
        Write-Host ("  {0}  {1,7} GB livres de {2,7} GB  ({3}% em uso)" -f `
            $_.DeviceID, $livre, $total, $uso) -ForegroundColor $cor
    }
}

function Show-DadosPessoais {
    Write-Titulo 'Pastas grandes do seu perfil (NÃO são apagadas)'
    Write-Host '  Medindo... isso pode levar um minuto.' -ForegroundColor DarkGray

    $itens = @()
    $bases = @($env:USERPROFILE + '\Desktop', "$env:LOCALAPPDATA", "$env:APPDATA")

    foreach ($base in $bases) {
        if (-not (Test-Path -LiteralPath $base)) { continue }
        foreach ($pasta in (Get-ChildItem -LiteralPath $base -Directory -Force -ErrorAction SilentlyContinue)) {
            if ($pasta.Name -eq 'Temp') { continue }
            $tam = Get-Tamanho $pasta.FullName
            if ($tam -ge 1GB) {
                $itens += [pscustomobject]@{
                    Caminho = $pasta.FullName.Replace($env:USERPROFILE, '~')
                    Bytes   = $tam
                }
            }
        }
    }

    $itens | Sort-Object Bytes -Descending | Select-Object -First 15 | ForEach-Object {
        Write-Host ("  {0,10}  {1}" -f (Format-Tamanho $_.Bytes), $_.Caminho)
    }
    Write-Host ''
    Write-Host '  Revise essas pastas manualmente: jogos, modelos de IA, vídeos e' -ForegroundColor DarkGray
    Write-Host '  projetos costumam ser o que realmente ocupa espaço.' -ForegroundColor DarkGray
}

function Show-Apps {
    $saida = Join-Path $script:BaseDir 'programas-instalados.csv'
    $chaves = @(
        'HKLM:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\Software\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $apps = foreach ($chave in $chaves) {
        Get-ItemProperty $chave -ErrorAction SilentlyContinue |
            Where-Object { $_.DisplayName } |
            Select-Object DisplayName, DisplayVersion, Publisher,
                          @{n = 'InstaladoEm'; e = { $_.InstallDate }}
    }
    $apps = $apps | Sort-Object DisplayName -Unique
    $apps | Export-Csv -LiteralPath $saida -NoTypeInformation -Encoding UTF8

    Write-Titulo 'Programas instalados'
    Write-Host ("  {0} programas encontrados." -f $apps.Count)
    Write-Host ("  Lista completa em: {0}" -f $saida) -ForegroundColor Green
    Write-Host '  Desinstale o que não usa em Configurações > Aplicativos.' -ForegroundColor DarkGray
}

# ----------------------------------------------------------------------------
# Execução principal
# ----------------------------------------------------------------------------

Show-Espaco

if ($ListarApps) { Show-Apps }

if ($Programas) {
    $lista = @(Get-ProgramasComUso)
    Write-Titulo 'Programas instalados e último uso (estimado)'

    $ordenada = $lista | Sort-Object `
        @{ Expression = { if ($_.UltimoUso) { $_.UltimoUso } else { [datetime]::MinValue } } }, Nome

    foreach ($p in $ordenada) {
        $nome = $p.Nome
        if ($nome.Length -gt 60) { $nome = $nome.Substring(0, 57) + '...' }
        $tam = if ($p.Tamanho -gt 0) { Format-Tamanho $p.Tamanho } else { '—' }

        $usoTexto = 'sem dados'
        if ($p.UltimoUso) {
            $usoTexto = Format-Idade $p.UltimoUso
            if ($p.Usos -gt 0) { $usoTexto += (" ({0}x)" -f $p.Usos) }
        } elseif ($p.Usos -gt 0) {
            $usoTexto = ("{0} uso(s)" -f $p.Usos)
        }

        Write-Host ("  {0,-60} {1,10}  {2}" -f $nome, $tam, $usoTexto)
    }

    $velhos = @($lista | Where-Object { $_.UltimoUso -and $_.UltimoUso -lt (Get-Date).AddDays(-180) })
    $sem = @($lista | Where-Object { -not $_.UltimoUso -and $_.Usos -eq 0 })

    Write-Host ''
    Write-Host ("  {0} programa(s). {1} sem uso há 180+ dias; {2} sem dados." -f `
        $lista.Count, $velhos.Count, $sem.Count) -ForegroundColor DarkGray
    Write-Host '  Fontes: histórico do Explorer e contagem do menu Iniciar.' -ForegroundColor DarkGray
    Write-Host ''
    Write-Host '  Para desinstalar, use a interface visual (aba Programas):' -ForegroundColor DarkGray
    Write-Host '    .\Limpar-Windows.cmd' -ForegroundColor Green
    exit 0
}

if ($Restos) {
    Write-Titulo 'Possíveis restos de programas desinstalados'
    $itens = @(Get-RestosProgramas -DiasMinimos $DiasRestos)

    if ($itens.Count -eq 0) {
        Write-Host ("  Nenhuma pasta sem alteração há {0}+ dias foi encontrada." -f $DiasRestos) -ForegroundColor Green
        exit 0
    }

    foreach ($r in ($itens | Sort-Object Bytes -Descending)) {
        Write-Host ("  {0,10}  {1}" -f (Format-Tamanho $r.Bytes), $r.Caminho)
        Write-Host ("              {0}  ·  {1} sem alteração" -f $r.Origem, (Format-Idade $r.UltimaAlteracao)) -ForegroundColor DarkGray
    }

    Write-Host ''
    Write-Host '  Confira o conteúdo antes de remover. Para enviar à Lixeira:'
    Write-Host '    .\Limpar-Windows.cmd  (aba Restos)' -ForegroundColor Green
    exit 0
}

if ($Caches) {
    Write-Titulo 'Caches de programas'
    $itens = @(Get-CachesProgramas)

    if ($itens.Count -eq 0) {
        Write-Host '  Nenhum cache acima de 20 MB encontrado.' -ForegroundColor Green
        exit 0
    }

    foreach ($c in ($itens | Sort-Object Bytes -Descending)) {
        Write-Host ("  {0,10}  {1}" -f (Format-Tamanho $c.Bytes), $c.Caminho)
        $tipo = ("{0}  ·  {1}" -f $c.Aplicativo, $c.Tipo)
        if ($c.EmUso) { $tipo += '  ·  em uso' }
        Write-Host ("              {0}" -f $tipo) -ForegroundColor DarkGray
    }

    [int64]$total = ($itens | Measure-Object Bytes -Sum).Sum
    Write-Host ''
    Write-Host ("  {0} cache(s), {1} no total." -f $itens.Count, (Format-Tamanho $total)) -ForegroundColor DarkGray
    Write-Host '  Para limpar, use a interface visual (aba Caches):'
    Write-Host '    .\Limpar-Windows.cmd' -ForegroundColor Green
    exit 0
}

if ($AppData) {
    Write-Titulo 'Uso do AppData'
    $pastas = @(Get-AppDataResumo)

    if ($pastas.Count -eq 0) {
        Write-Host '  Nenhuma pasta acima de 25 MB encontrada.' -ForegroundColor Green
        exit 0
    }

    foreach ($p in ($pastas | Sort-Object Bytes -Descending)) {
        Write-Host ("  {0,10}  {1}" -f (Format-Tamanho $p.Bytes), $p.Caminho)
        $extra = ''
        if ($p.Rotulo) { $extra = '  ·  ' + $p.Rotulo }
        Write-Host ("              {0}  ·  alterado {1}{2}" -f $p.Raiz, (Format-Idade $p.UltimaAlteracao), $extra) -ForegroundColor DarkGray
    }

    [int64]$total = ($pastas | Measure-Object Bytes -Sum).Sum
    Write-Host ''
    Write-Host ("  {0} pasta(s), {1} (acima de 25 MB)." -f $pastas.Count, (Format-Tamanho $total)) -ForegroundColor DarkGray
    Write-Host '  Para explorar subpastas, use a interface visual (aba AppData):'
    Write-Host '    .\Limpar-Windows.cmd' -ForegroundColor Green
    exit 0
}

if ($Explicar) {
    $alvos = if ($Categorias) { @($Categorias) } else { @($Def.Keys) }

    Write-Titulo 'O que cada categoria faz'

    foreach ($nome in $alvos) {
        if (-not $Def.Contains($nome)) {
            Write-Host ("  Categoria inválida: {0}" -f $nome) -ForegroundColor Red
            continue
        }
        $d = $Def[$nome]
        $admin = if ($d.Admin) { 'sim' } else { 'não' }

        Write-Host ''
        Write-Host ("  {0}" -f $d.Titulo) -ForegroundColor Cyan
        Write-Host ("  Impacto: {0}  |  Admin: {1}" -f $d.Impacto, $admin) -ForegroundColor DarkGray
        Write-Host ''
        Write-Host '  O que é:' -ForegroundColor Gray
        Write-Paragrapho $d.OQueE
        Write-Host '  Se apagar:' -ForegroundColor Gray
        Write-Paragrapho $d.SeApagar
    }

    Write-Host ''
    exit 0
}

if ($PSBoundParameters.ContainsKey('Categorias') -and $Categorias) {
    $lista = @($Categorias)
} else {
    $lista = @('Temp', 'Lixeira', 'Miniaturas', 'Relatorios', 'Update', 'Delivery')
}
if ($Pesados) { $lista += @('DISM', 'Hibernacao') }

$lista = $lista | Select-Object -Unique
$invalidas = $lista | Where-Object { -not $Def.Contains($_) }
if ($invalidas) {
    Write-Host ''
    Write-Host ("Categoria(s) inválida(s): {0}" -f ($invalidas -join ', ')) -ForegroundColor Red
    Write-Host ("Válidas: {0}" -f (($Def.Keys) -join ', ')) -ForegroundColor Yellow
    exit 1
}

Write-Titulo 'O que pode ser liberado'

$linhas = foreach ($nome in $lista) {
    $tam = Get-CategoriaTamanho $nome
    [pscustomobject]@{
        Categoria = $Def[$nome].Titulo
        Tamanho   = Format-Tamanho $tam
        Admin     = if ($Def[$nome].Admin -and -not $script:EhAdmin) { 'sim (faltando)' }
                    elseif ($Def[$nome].Admin) { 'sim' } else { 'não' }
        Detalhe   = $Def[$nome].Detalhe
    }
}
$linhas | Format-Table -AutoSize | Out-String -Width 200 | Write-Host

[bool]$precisaAdmin = @($lista | Where-Object { $Def[$_].Admin }).Count -gt 0
if ($precisaAdmin -and -not $script:EhAdmin) {
    Write-Host '  Aviso: algumas categorias precisam de PowerShell como Administrador.' -ForegroundColor Yellow
}

if (-not $Rapido) { Show-DadosPessoais }

if (-not $Executar) {
    Write-Titulo 'Modo análise - nada foi apagado'
    Write-Host '  Para limpar as categorias acima:'
    Write-Host '    .\Limpar-Windows.ps1 -Executar' -ForegroundColor Green
    Write-Host ''
    Write-Host '  Para incluir WinSxS e hibernação (ganho maior, efeitos colaterais):'
    Write-Host '    .\Limpar-Windows.ps1 -Executar -Pesados' -ForegroundColor Green
    Write-Host ''
    Write-Host '  Interface visual:'
    Write-Host '    .\Limpar-Windows-GUI.ps1' -ForegroundColor Green
    Write-Host ''
    Write-Host '  Para ver programas instalados e decidir o que desinstalar:'
    Write-Host '    .\Limpar-Windows.ps1 -ListarApps' -ForegroundColor Green
    Write-Host ''
    Write-Host '  Para entender o que cada categoria é e o que acontece ao apagar:'
    Write-Host '    .\Limpar-Windows.ps1 -Explicar' -ForegroundColor Green
    exit 0
}

# ----------------------------------------------------------------------------
# Confirmação e execução
# ----------------------------------------------------------------------------

if (-not $Sim) {
    Write-Host ''
    $resposta = Read-Host 'Executar a limpeza dessas categorias? (s/N)'
    if ($resposta -notmatch '^(s|sim|y|yes)$') {
        Write-Log 'Cancelado pelo usuário.' 'Yellow'
        exit 0
    }
}

$livreAntes = Get-EspacoLivre -Drive 'C:'

Write-Titulo 'Limpando'
Write-Log ("Início da limpeza - {0}" -f (Get-Date)) 'Cyan'

[int64]$totalLiberado = 0
foreach ($nome in $lista) {
    Write-Log ("[{0}] {1}" -f $nome, $Def[$nome].Titulo) 'Cyan'
    try {
        $totalLiberado += (Invoke-LimpezaCategoria -Nome $nome -DiasMinimos $DiasMinimos)
    } catch {
        Write-Log ("  Falhou: {0}" -f $_.Exception.Message) 'Red'
    }
}

$livreDepois = Get-EspacoLivre -Drive 'C:'
$delta = $livreDepois - $livreAntes

Write-Titulo 'Resultado'
Write-Log ("Total estimado liberado : {0}" -f (Format-Tamanho $totalLiberado)) 'Green'
Write-Log ("Espaço livre em C:       {0} -> {1}" -f (Format-Tamanho $livreAntes), (Format-Tamanho $livreDepois)) 'Green'
Write-Log ("Diferença real          : {0}" -f (Format-Tamanho ([math]::Max(0, $delta)))) 'Green'
Write-Log ("Log salvo em            : {0}" -f $script:LogFile) 'DarkGray'
