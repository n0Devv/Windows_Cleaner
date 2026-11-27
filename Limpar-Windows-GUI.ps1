#Requires -Version 5.1
<#
.SYNOPSIS
    Interface visual para limpeza, desinstalação e remoção de restos no Windows.

.DESCRIPTION
    Três abas:
      Limpeza   - caches e arquivos temporários (mesmas categorias do CLI);
      Programas - programas instalados com estimativa de último uso e
                  desinstalação pelo desinstalador oficial de cada um;
      Restos    - pastas que não correspondem a nenhum programa instalado,
                  enviadas para a Lixeira (reversível).

    Medição, leitura e limpeza rodam em segundo plano.

.EXAMPLE
    .\Limpar-Windows-GUI.ps1

.EXAMPLE
    .\Limpar-Windows-GUI.ps1 -Teste
    Apenas valida que a interface carrega, sem abrir a janela.
#>
[CmdletBinding()]
param(
    [switch]$Teste
)

# WPF exige STA. Se o host não estiver em STA, relança em um processo STA.
if ([Threading.Thread]::CurrentThread.ApartmentState -ne [Threading.ApartmentState]::STA) {
    $arquivo = $PSCommandPath
    if ($arquivo) {
        Start-Process -FilePath 'powershell.exe' -ArgumentList @(
            '-NoProfile', '-ExecutionPolicy', 'Bypass', '-Sta', '-File', "`"$arquivo`""
        )
    }
    exit
}

Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase

$script:BaseDir    = if ($PSScriptRoot) { $PSScriptRoot } else { Split-Path -Parent $MyInvocation.MyCommand.Path }
$script:CorePath   = Join-Path $script:BaseDir 'Limpar-Windows.Core.ps1'
$script:CaminhoPsi = $PSCommandPath
$script:EhAdmin    = ([Security.Principal.WindowsPrincipal] `
                        [Security.Principal.WindowsIdentity]::GetCurrent()
                      ).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

if (-not (Test-Path -LiteralPath $script:CorePath)) {
    [System.Windows.MessageBox]::Show(
        "Núcleo não encontrado:`n$($script:CorePath)",
        'Limpeza do Windows', 'OK', 'Error') | Out-Null
    exit 1
}

. $script:CorePath

# ----------------------------------------------------------------------------
# Paleta e helpers
# ----------------------------------------------------------------------------

$script:CorAccent     = '#0F6CBD'
$script:CorTexto      = '#111827'
$script:CorMuted      = '#6B7280'
$script:CorPerigo     = '#B91C1C'
$script:CorBorda      = '#E5E7EB'
$script:CorBordaHover = '#CBD5E1'

$script:CacheCores = @{}
function Nova-Cor {
    param([string]$Hex)
    if (-not $script:CacheCores.ContainsKey($Hex)) {
        $script:CacheCores[$Hex] = (New-Object System.Windows.Media.BrushConverter).ConvertFromString($Hex)
    }
    return $script:CacheCores[$Hex]
}

$script:MapaCoresClaro = @{
    'Gray'     = '#4B5563'
    'DarkGray' = '#6B7280'
    'Green'    = '#15803D'
    'Yellow'   = '#B45309'
    'Red'      = '#B91C1C'
    'Cyan'     = '#0E7490'
    'White'    = '#111827'
}

$script:MapaCoresEscuro = @{
    'Gray'     = '#C9CED6'
    'DarkGray' = '#9CA3AF'
    'Green'    = '#4ADE80'
    'Yellow'   = '#FBBF24'
    'Red'      = '#F87171'
    'Cyan'     = '#22D3EE'
    'White'    = '#F3F4F6'
}

$script:MapaCores = $script:MapaCoresClaro

$script:CorCartao       = '#FFFFFF'
$script:CorRotulo       = '#9CA3AF'
$script:CorFundoDetalhe = '#F9FAFB'
$script:CorBordaDetalhe = '#EEF2F7'
$script:CorAviso        = '#B45309'
$script:CorVerde        = '#15803D'
$script:CorCyan         = '#0E7490'

$script:Temas = @{
    'Claro' = @{
        Janela = '#F3F4F6'; Cartao = '#FFFFFF'; Borda = '#E5E7EB'; BordaHover = '#CBD5E1'
        Texto = '#111827'; Muted = '#6B7280'; Rotulo = '#9CA3AF'
        Accent = '#0F6CBD'; AccentHover = '#115EA3'
        BotaoPrimario = '#0F6CBD'; Perigo = '#B91C1C'; PerigoBotao = '#B91C1C'
        BotaoFundo = '#FFFFFF'; BotaoTexto = '#1F2937'; BotaoBorda = '#D1D5DB'
        BannerFundo = '#FFF7ED'; BannerBorda = '#FDBA74'; BannerTexto = '#9A3412'
        LogTexto = '#374151'; FundoDetalhe = '#F9FAFB'; BordaDetalhe = '#EEF2F7'
        Aviso = '#B45309'; Verde = '#15803D'; Cyan = '#0E7490'
    }
    'Escuro' = @{
        Janela = '#111318'; Cartao = '#1B1E24'; Borda = '#2C313A'; BordaHover = '#3D4552'
        Texto = '#E5E7EB'; Muted = '#9CA3AF'; Rotulo = '#6B7280'
        Accent = '#4C9AFF'; AccentHover = '#7AB8FF'
        BotaoPrimario = '#1D4ED8'; Perigo = '#F87171'; PerigoBotao = '#B91C1C'
        BotaoFundo = '#23272F'; BotaoTexto = '#E5E7EB'; BotaoBorda = '#3A4150'
        BannerFundo = '#2A1F12'; BannerBorda = '#7C4A1E'; BannerTexto = '#FDBA74'
        LogTexto = '#D1D5DB'; FundoDetalhe = '#15181D'; BordaDetalhe = '#262B33'
        Aviso = '#FBBF24'; Verde = '#4ADE80'; Cyan = '#22D3EE'
    }
}

$script:TemaAtual    = 'Claro'
$script:ArquivoTema  = Join-Path $env:LOCALAPPDATA 'Limpar-Windows\tema.txt'

function Get-TemaSalvo {
    try {
        if (Test-Path -LiteralPath $script:ArquivoTema) {
            $t = (Get-Content -LiteralPath $script:ArquivoTema -Raw).Trim()
            if ($script:Temas.ContainsKey($t)) { return $t }
        }
    } catch { }
    return 'Claro'
}

function Salvar-Tema {
    param([string]$Nome)
    try {
        $dir = Split-Path -Parent $script:ArquivoTema
        if (-not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        Set-Content -LiteralPath $script:ArquivoTema -Value $Nome -Encoding ASCII
    } catch { }
}

function Aplicar-Tema {
    param([string]$Nome, [switch]$Inicial)

    if (-not $script:Temas.ContainsKey($Nome)) { $Nome = 'Claro' }
    $p = $script:Temas[$Nome]
    $script:TemaAtual = $Nome

    $script:CorCartao       = $p.Cartao
    $script:CorBorda        = $p.Borda
    $script:CorBordaHover   = $p.BordaHover
    $script:CorTexto        = $p.Texto
    $script:CorMuted        = $p.Muted
    $script:CorRotulo       = $p.Rotulo
    $script:CorAccent       = $p.Accent
    $script:CorAccentHover  = $p.AccentHover
    $script:CorPerigo       = $p.Perigo
    $script:CorFundoDetalhe = $p.FundoDetalhe
    $script:CorBordaDetalhe = $p.BordaDetalhe
    $script:CorAviso        = $p.Aviso
    $script:CorVerde        = $p.Verde
    $script:CorCyan         = $p.Cyan
    $script:MapaCores = if ($Nome -eq 'Escuro') { $script:MapaCoresEscuro } else { $script:MapaCoresClaro }

    $recursos = @{
        'CorJanela'        = $p.Janela
        'CorCartao'        = $p.Cartao
        'CorBorda'         = $p.Borda
        'CorTexto'         = $p.Texto
        'CorMuted'         = $p.Muted
        'CorAccent'        = $p.Accent
        'CorAccentHover'   = $p.AccentHover
        'CorBotaoPrimario' = $p.BotaoPrimario
        'CorPerigoBotao'   = $p.PerigoBotao
        'CorBotaoFundo'    = $p.BotaoFundo
        'CorBotaoTexto'    = $p.BotaoTexto
        'CorBotaoBorda'    = $p.BotaoBorda
        'CorBannerFundo'   = $p.BannerFundo
        'CorBannerBorda'   = $p.BannerBorda
        'CorBannerTexto'   = $p.BannerTexto
        'CorLogTexto'      = $p.LogTexto
    }
    foreach ($chave in $recursos.Keys) {
        $win.Resources[$chave] = Nova-Cor $recursos[$chave]
    }

    if ($BtnTema) {
        $BtnTema.Content = if ($Nome -eq 'Escuro') { 'Tema claro' } else { 'Tema escuro' }
    }

    if (-not $Inicial) {
        # Uma expansão em andamento perde a referência ao ser reconstruída
        $script:AppDataPendente = $null
        $script:AppDataFilhosTemp = @()

        Construir-Categorias
        if ($script:Programas.Count -gt 0) { Aplicar-FiltroProgramas }
        if ($script:Restos.Count -gt 0) { Construir-Restos $script:Restos }
        if ($script:Caches.Count -gt 0) { Construir-Caches $script:Caches }
        if ($script:AppDataPastas.Count -gt 0) { Construir-AppData $script:AppDataPastas }
        Renderizar-Log
        Update-Disco
        Salvar-Tema $Nome
    }
}

# ----------------------------------------------------------------------------
# XAML
# ----------------------------------------------------------------------------

$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Limpeza do Windows"
        Height="850" Width="1000" MinHeight="640" MinWidth="860"
        WindowStartupLocation="CenterScreen"
        Background="{DynamicResource CorJanela}"
        FontFamily="Segoe UI" FontSize="13"
        UseLayoutRounding="True" SnapsToDevicePixels="True">

  <Window.Resources>
    <SolidColorBrush x:Key="CorJanela" Color="#F3F4F6"/>
    <SolidColorBrush x:Key="CorCartao" Color="#FFFFFF"/>
    <SolidColorBrush x:Key="CorBorda" Color="#E5E7EB"/>
    <SolidColorBrush x:Key="CorTexto" Color="#111827"/>
    <SolidColorBrush x:Key="CorMuted" Color="#6B7280"/>
    <SolidColorBrush x:Key="CorAccent" Color="#0F6CBD"/>
    <SolidColorBrush x:Key="CorAccentHover" Color="#115EA3"/>
    <SolidColorBrush x:Key="CorBotaoPrimario" Color="#0F6CBD"/>
    <SolidColorBrush x:Key="CorPerigoBotao" Color="#B91C1C"/>
    <SolidColorBrush x:Key="CorBotaoFundo" Color="#FFFFFF"/>
    <SolidColorBrush x:Key="CorBotaoTexto" Color="#1F2937"/>
    <SolidColorBrush x:Key="CorBotaoBorda" Color="#D1D5DB"/>
    <SolidColorBrush x:Key="CorBannerFundo" Color="#FFF7ED"/>
    <SolidColorBrush x:Key="CorBannerBorda" Color="#FDBA74"/>
    <SolidColorBrush x:Key="CorBannerTexto" Color="#9A3412"/>
    <SolidColorBrush x:Key="CorLogTexto" Color="#374151"/>

    <Style x:Key="Botao" TargetType="Button">
      <Setter Property="Background" Value="{DynamicResource CorBotaoFundo}"/>
      <Setter Property="Foreground" Value="{DynamicResource CorBotaoTexto}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource CorBotaoBorda}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="14,7"/>
      <Setter Property="FontSize" Value="12.5"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Grid>
              <Border x:Name="fundo"
                      Background="{TemplateBinding Background}"
                      BorderBrush="{TemplateBinding BorderBrush}"
                      BorderThickness="{TemplateBinding BorderThickness}"
                      CornerRadius="6"/>
              <Border x:Name="brilho" Background="#FFFFFF" Opacity="0" CornerRadius="6"/>
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"
                                Margin="{TemplateBinding Padding}"/>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="brilho" Property="Opacity" Value="0.16"/>
              </Trigger>
              <Trigger Property="IsPressed" Value="True">
                <Setter TargetName="brilho" Property="Opacity" Value="0.30"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False">
                <Setter Property="Opacity" Value="0.45"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="BotaoPrimario" TargetType="Button" BasedOn="{StaticResource Botao}">
      <Setter Property="Background" Value="{DynamicResource CorBotaoPrimario}"/>
      <Setter Property="Foreground" Value="#FFFFFF"/>
      <Setter Property="BorderBrush" Value="{DynamicResource CorBotaoPrimario}"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Padding" Value="18,8"/>
    </Style>

    <Style x:Key="BotaoPerigo" TargetType="Button" BasedOn="{StaticResource Botao}">
      <Setter Property="Background" Value="{DynamicResource CorPerigoBotao}"/>
      <Setter Property="Foreground" Value="#FFFFFF"/>
      <Setter Property="BorderBrush" Value="{DynamicResource CorPerigoBotao}"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Padding" Value="18,8"/>
    </Style>

    <Style x:Key="Link" TargetType="Button">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Foreground" Value="{DynamicResource CorAccent}"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Padding" Value="0"/>
      <Setter Property="FontSize" Value="11.5"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <TextBlock x:Name="texto"
                       Text="{Binding Content, RelativeSource={RelativeSource TemplatedParent}}"
                       Foreground="{TemplateBinding Foreground}"
                       FontSize="{TemplateBinding FontSize}"
                       TextDecorations="Underline"/>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter TargetName="texto" Property="Foreground" Value="{DynamicResource CorAccentHover}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="TabItem">
      <Setter Property="FontSize" Value="13.5"/>
      <Setter Property="Padding" Value="6,8,6,8"/>
      <Setter Property="Margin" Value="0,0,10,0"/>
      <Setter Property="MinWidth" Value="120"/>
      <Setter Property="Foreground" Value="{DynamicResource CorMuted}"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="TabItem">
            <Border x:Name="aba" Background="Transparent" BorderThickness="0,0,0,2"
                    BorderBrush="Transparent" Padding="{TemplateBinding Padding}">
              <ContentPresenter ContentSource="Header" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsSelected" Value="True">
                <Setter TargetName="aba" Property="BorderBrush" Value="{DynamicResource CorAccent}"/>
                <Setter Property="Foreground" Value="{DynamicResource CorAccent}"/>
                <Setter Property="FontWeight" Value="SemiBold"/>
              </Trigger>
              <Trigger Property="IsMouseOver" Value="True">
                <Setter Property="Foreground" Value="{DynamicResource CorAccentHover}"/>
              </Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="CheckBox">
      <Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="FontSize" Value="15"/>
      <Setter Property="Foreground" Value="{DynamicResource CorTexto}"/>
    </Style>

    <Style TargetType="ComboBox">
      <Setter Property="Foreground" Value="{DynamicResource CorTexto}"/>
      <Setter Property="Background" Value="{DynamicResource CorCartao}"/>
      <Setter Property="BorderBrush" Value="{DynamicResource CorBorda}"/>
      <Setter Property="BorderThickness" Value="1"/>
      <Setter Property="Padding" Value="9,5"/>
      <Setter Property="MinHeight" Value="30"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ComboBox">
            <Grid>
              <Border x:Name="fundo"
                      Background="{TemplateBinding Background}"
                      BorderBrush="{TemplateBinding BorderBrush}"
                      BorderThickness="{TemplateBinding BorderThickness}"
                      CornerRadius="6"/>
              <Grid Margin="{TemplateBinding Padding}">
                <Grid.ColumnDefinitions>
                  <ColumnDefinition Width="*"/>
                  <ColumnDefinition Width="Auto"/>
                </Grid.ColumnDefinitions>
                <ContentPresenter VerticalAlignment="Center"
                                  Content="{TemplateBinding SelectionBoxItem}"
                                  ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}"
                                  ContentStringFormat="{TemplateBinding SelectionBoxItemStringFormat}"/>
                <Path Grid.Column="1" Data="M 0 0 L 4 4 L 8 0"
                      Stroke="{DynamicResource CorMuted}" StrokeThickness="1.4"
                      VerticalAlignment="Center" Margin="8,1,0,0"/>
              </Grid>
              <ToggleButton Focusable="False" ClickMode="Press"
                            Background="Transparent" BorderThickness="0"
                            IsChecked="{Binding IsDropDownOpen, Mode=TwoWay, RelativeSource={RelativeSource TemplatedParent}}">
                <ToggleButton.Template>
                  <ControlTemplate TargetType="ToggleButton">
                    <Border Background="Transparent"/>
                  </ControlTemplate>
                </ToggleButton.Template>
              </ToggleButton>
              <Popup x:Name="PART_Popup"
                     IsOpen="{TemplateBinding IsDropDownOpen}"
                     Placement="Bottom" AllowsTransparency="True"
                     Focusable="False" PopupAnimation="Slide">
                <Border Background="{DynamicResource CorCartao}"
                        BorderBrush="{DynamicResource CorBorda}"
                        BorderThickness="1" CornerRadius="6"
                        MinWidth="{TemplateBinding ActualWidth}"
                        MaxHeight="260" Margin="0,3,0,0">
                  <ScrollViewer>
                    <ItemsPresenter/>
                  </ScrollViewer>
                </Border>
              </Popup>
            </Grid>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style TargetType="ComboBoxItem">
      <Setter Property="Foreground" Value="{DynamicResource CorTexto}"/>
      <Setter Property="Background" Value="{DynamicResource CorCartao}"/>
      <Setter Property="Padding" Value="8,5"/>
    </Style>
  </Window.Resources>

  <Grid Margin="22,20,22,18">
    <Grid.RowDefinitions>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="*"/>
      <RowDefinition Height="Auto"/>
      <RowDefinition Height="150"/>
    </Grid.RowDefinitions>

    <Grid Grid.Row="0" Margin="0,0,0,10">
      <Grid.ColumnDefinitions>
        <ColumnDefinition Width="*"/>
        <ColumnDefinition Width="Auto"/>
      </Grid.ColumnDefinitions>
      <StackPanel>
        <TextBlock Text="Limpeza do Windows" FontSize="26" FontWeight="SemiBold"
                   Foreground="{DynamicResource CorTexto}"/>
        <TextBlock Text="Limpeza, programas, caches, restos e AppData. Nada é apagado sem confirmação."
                   FontSize="13" Foreground="{DynamicResource CorMuted}" Margin="0,3,0,0"/>
      </StackPanel>
      <StackPanel Grid.Column="1" Orientation="Horizontal" VerticalAlignment="Center">
        <Border Background="{DynamicResource CorCartao}" BorderBrush="{DynamicResource CorBorda}"
                BorderThickness="1" CornerRadius="8" Padding="14,8" Margin="0,0,8,0">
          <TextBlock x:Name="TextoDisco" Text="—" FontSize="12.5" Foreground="{DynamicResource CorTexto}"/>
        </Border>
        <Button x:Name="BtnTema" Content="Tema escuro" Style="{StaticResource Botao}"/>
      </StackPanel>
    </Grid>

    <Border x:Name="BannerAdmin" Grid.Row="1" Visibility="Collapsed"
            Background="{DynamicResource CorBannerFundo}" BorderBrush="{DynamicResource CorBannerBorda}" BorderThickness="1"
            CornerRadius="8" Padding="14,10" Margin="0,0,0,10">
      <Grid>
        <Grid.ColumnDefinitions>
          <ColumnDefinition Width="*"/>
          <ColumnDefinition Width="Auto"/>
        </Grid.ColumnDefinitions>
        <TextBlock Text="Algumas opções e a desinstalação de programas precisam de administrador."
                   Foreground="{DynamicResource CorBannerTexto}" VerticalAlignment="Center" TextWrapping="Wrap"/>
        <Button x:Name="BtnAdmin" Grid.Column="1" Content="Reabrir como administrador"
                Style="{StaticResource Botao}" Padding="12,5" Margin="12,0,0,0"/>
      </Grid>
    </Border>

    <TabControl x:Name="Abas" Grid.Row="2" Background="Transparent"
                BorderThickness="0" Padding="0">

      <TabItem Header="Limpeza">
        <Grid Margin="0,8,0,0">
          <Grid.RowDefinitions>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
          </Grid.RowDefinitions>

          <ScrollViewer x:Name="ListaScroll" Grid.Row="0"
                        VerticalScrollBarVisibility="Auto" Padding="0,0,6,0">
            <StackPanel x:Name="PainelCategorias"/>
          </ScrollViewer>

          <Grid Grid.Row="1" Margin="0,10,0,0">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="Auto"/>
              <ColumnDefinition Width="Auto"/>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <Button x:Name="BtnAnalisar" Content="Atualizar medidas"
                    Style="{StaticResource Botao}"/>
            <Button x:Name="BtnRecomendados" Grid.Column="1" Content="Selecionar recomendados"
                    Style="{StaticResource Botao}" Margin="8,0,0,0"/>
            <Button x:Name="BtnDesmarcar" Grid.Column="2" Content="Desmarcar tudo"
                    Style="{StaticResource Botao}" Margin="8,0,0,0" HorizontalAlignment="Left"/>
            <Button x:Name="BtnLimpar" Grid.Column="3" Content="Limpar selecionados"
                    Style="{StaticResource BotaoPrimario}"/>
          </Grid>
        </Grid>
      </TabItem>

      <TabItem Header="Programas">
        <Grid Margin="0,8,0,0">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
          </Grid.RowDefinitions>

          <Grid Grid.Row="0" Margin="0,0,0,10">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="Auto"/>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="Mostrar:" VerticalAlignment="Center"
                         Foreground="{DynamicResource CorMuted}" Margin="0,0,8,0"/>
              <ComboBox x:Name="ComboFiltro" Width="205" SelectedIndex="0" VerticalAlignment="Center">
                <ComboBoxItem Content="Todos os programas"/>
                <ComboBoxItem Content="Sem uso há 90+ dias"/>
                <ComboBoxItem Content="Sem uso há 180+ dias"/>
                <ComboBoxItem Content="Sem dados de uso"/>
                <ComboBoxItem Content="Pouco usados (1 a 5 usos)"/>
              </ComboBox>
              <CheckBox x:Name="ChkComponentes" Content="Incluir componentes do sistema"
                        FontSize="12" Margin="14,0,0,0" VerticalAlignment="Center"/>
            </StackPanel>
            <TextBlock x:Name="TextoInfoProgramas" Grid.Column="1" VerticalAlignment="Center"
                       Margin="14,0" Foreground="{DynamicResource CorMuted}" TextTrimming="CharacterEllipsis"/>
            <Button x:Name="BtnAtualizarProgramas" Grid.Column="2" Content="Atualizar lista"
                    Style="{StaticResource Botao}"/>
          </Grid>

          <ScrollViewer x:Name="ScrollProgramas" Grid.Row="1"
                        VerticalScrollBarVisibility="Auto" Padding="0,0,6,0">
            <StackPanel x:Name="PainelProgramas"/>
          </ScrollViewer>

          <Grid Grid.Row="2" Margin="0,10,0,0">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <TextBlock x:Name="TextoStatusProgramas" VerticalAlignment="Center"
                       Foreground="{DynamicResource CorMuted}"
                       Text="O último uso é uma estimativa baseada no acesso aos executáveis."/>
            <Button x:Name="BtnDesinstalar" Grid.Column="1" Content="Desinstalar selecionados"
                    Style="{StaticResource BotaoPerigo}"/>
          </Grid>
        </Grid>
      </TabItem>

      <TabItem Header="Restos">
        <Grid Margin="0,8,0,0">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
          </Grid.RowDefinitions>

          <StackPanel Grid.Row="0" Margin="0,0,0,10">
            <TextBlock TextWrapping="Wrap" Foreground="{DynamicResource CorMuted}" FontSize="12.5"
                       Text="Procura pastas em Program Files, ProgramData e AppData que não correspondem a nenhum programa instalado. É uma triagem: confira o conteúdo antes. O que for removido vai para a Lixeira."/>
            <StackPanel Orientation="Horizontal" Margin="0,10,0,0">
              <TextBlock Text="Sem alteração há:" VerticalAlignment="Center"
                         Foreground="{DynamicResource CorMuted}" Margin="0,0,8,0"/>
              <ComboBox x:Name="ComboDias" Width="110" SelectedIndex="0" VerticalAlignment="Center">
                <ComboBoxItem Content="7 dias"/>
                <ComboBoxItem Content="14 dias"/>
                <ComboBoxItem Content="30 dias"/>
                <ComboBoxItem Content="90 dias"/>
                <ComboBoxItem Content="180 dias"/>
              </ComboBox>
              <Button x:Name="BtnProcurarRestos" Content="Procurar restos"
                      Margin="10,0,0,0" Style="{StaticResource Botao}"/>
              <TextBlock x:Name="TextoInfoRestos" VerticalAlignment="Center"
                         Margin="14,0,0,0" Foreground="{DynamicResource CorMuted}"/>
            </StackPanel>
          </StackPanel>

          <ScrollViewer x:Name="ScrollRestos" Grid.Row="1"
                        VerticalScrollBarVisibility="Auto" Padding="0,0,6,0">
            <StackPanel x:Name="PainelRestos"/>
          </ScrollViewer>

          <Grid Grid.Row="2" Margin="0,10,0,0">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <TextBlock x:Name="TextoStatusRestos" VerticalAlignment="Center"
                       Foreground="{DynamicResource CorMuted}" Text="Nenhuma busca realizada."/>
            <Button x:Name="BtnRemoverRestos" Grid.Column="1" Content="Enviar para a Lixeira"
                    Style="{StaticResource BotaoPerigo}"/>
          </Grid>
        </Grid>
      </TabItem>

      <TabItem Header="Caches">
        <Grid Margin="0,8,0,0">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
          </Grid.RowDefinitions>

          <StackPanel Grid.Row="0" Margin="0,0,0,10">
            <TextBlock TextWrapping="Wrap" Foreground="{DynamicResource CorMuted}" FontSize="12.5"
                       Text="Caches de apps e ferramentas (JetBrains, npm, uv, Bun, Steam, NVIDIA, Postman...). Só pastas de cache entram aqui; documentos, projetos, saves e modelos não são tocados. Navegadores ficam na aba Limpeza."/>
            <StackPanel Orientation="Horizontal" Margin="0,10,0,0">
              <Button x:Name="BtnProcurarCaches" Content="Procurar caches"
                      Style="{StaticResource Botao}"/>
              <TextBlock x:Name="TextoInfoCaches" VerticalAlignment="Center"
                         Margin="14,0,0,0" Foreground="{DynamicResource CorMuted}"/>
            </StackPanel>
          </StackPanel>

          <ScrollViewer x:Name="ScrollCaches" Grid.Row="1"
                        VerticalScrollBarVisibility="Auto" Padding="0,0,6,0">
            <StackPanel x:Name="PainelCaches"/>
          </ScrollViewer>

          <Grid Grid.Row="2" Margin="0,10,0,0">
            <Grid.ColumnDefinitions>
              <ColumnDefinition Width="*"/>
              <ColumnDefinition Width="Auto"/>
            </Grid.ColumnDefinitions>
            <TextBlock x:Name="TextoStatusCaches" VerticalAlignment="Center"
                       Foreground="{DynamicResource CorMuted}" Text="Clique em Procurar caches."/>
            <Button x:Name="BtnLimparCaches" Grid.Column="1" Content="Limpar selecionados"
                    Style="{StaticResource BotaoPerigo}"/>
          </Grid>
        </Grid>
      </TabItem>

      <TabItem Header="AppData">
        <Grid Margin="0,8,0,0">
          <Grid.RowDefinitions>
            <RowDefinition Height="Auto"/>
            <RowDefinition Height="*"/>
            <RowDefinition Height="Auto"/>
          </Grid.RowDefinitions>

          <StackPanel Grid.Row="0" Margin="0,0,0,10">
            <TextBlock TextWrapping="Wrap" Foreground="{DynamicResource CorMuted}" FontSize="12.5"
                       Text="Onde o espaço está em AppData (Local, Roaming e LocalLow). Use Ver conteúdo para abrir as subpastas. Esta aba não apaga nada: para limpar, use as abas Caches ou Restos."/>
            <StackPanel Orientation="Horizontal" Margin="0,10,0,0">
              <Button x:Name="BtnAnalisarAppData" Content="Analisar AppData"
                      Style="{StaticResource Botao}"/>
              <TextBlock x:Name="TextoInfoAppData" VerticalAlignment="Center"
                         Margin="14,0,0,0" Foreground="{DynamicResource CorMuted}"/>
            </StackPanel>
          </StackPanel>

          <ScrollViewer x:Name="ScrollAppData" Grid.Row="1"
                        VerticalScrollBarVisibility="Auto" Padding="0,0,6,0">
            <StackPanel x:Name="PainelAppData"/>
          </ScrollViewer>

          <TextBlock x:Name="TextoStatusAppData" Grid.Row="2" Margin="0,10,0,0"
                     Foreground="{DynamicResource CorMuted}"
                     Text="Clique em Analisar AppData."
                     TextTrimming="CharacterEllipsis"/>
        </Grid>
      </TabItem>
    </TabControl>

    <StackPanel Grid.Row="3" Margin="0,4,0,8">
      <ProgressBar x:Name="Barra" Height="3" Visibility="Collapsed"
                   Foreground="{DynamicResource CorAccent}" Background="{DynamicResource CorBorda}"
                   BorderThickness="0" IsIndeterminate="True"/>
      <TextBlock x:Name="TextoStatusGlobal" Text="Pronto." FontSize="11.5"
                 Foreground="{DynamicResource CorMuted}" Margin="0,6,0,0"
                 TextTrimming="CharacterEllipsis"/>
    </StackPanel>

    <Border Grid.Row="4" Background="{DynamicResource CorCartao}" BorderBrush="{DynamicResource CorBorda}"
            BorderThickness="1" CornerRadius="8" Padding="12,8">
      <DockPanel>
        <TextBlock DockPanel.Dock="Top" Text="REGISTRO" FontSize="10"
                   FontWeight="SemiBold" Foreground="{DynamicResource CorMuted}" Margin="0,0,0,4"/>
        <RichTextBox x:Name="CaixaLog" IsReadOnly="True" Background="Transparent"
                     BorderThickness="0" VerticalScrollBarVisibility="Auto"
                     FontFamily="Consolas" FontSize="12" Foreground="{DynamicResource CorLogTexto}"/>
      </DockPanel>
    </Border>
  </Grid>
</Window>
'@

try {
    $leitor = New-Object System.Xml.XmlNodeReader ([xml]$xaml)
    $win    = [System.Windows.Markup.XamlReader]::Load($leitor)
} catch {
    Write-Host ("Falha ao carregar a interface: {0}" -f $_.Exception.Message) -ForegroundColor Red
    exit 1
}

$PainelCategorias     = $win.FindName('PainelCategorias')
$ListaScroll          = $win.FindName('ListaScroll')
$TextoDisco           = $win.FindName('TextoDisco')
$TextoStatusGlobal    = $win.FindName('TextoStatusGlobal')
$Barra                = $win.FindName('Barra')
$CaixaLog             = $win.FindName('CaixaLog')
$BannerAdmin          = $win.FindName('BannerAdmin')
$BtnAdmin             = $win.FindName('BtnAdmin')
$BtnTema              = $win.FindName('BtnTema')
$BtnAnalisar          = $win.FindName('BtnAnalisar')
$BtnLimpar            = $win.FindName('BtnLimpar')
$BtnRecomendados      = $win.FindName('BtnRecomendados')
$BtnDesmarcar         = $win.FindName('BtnDesmarcar')
$Abas                 = $win.FindName('Abas')
$ComboFiltro          = $win.FindName('ComboFiltro')
$ChkComponentes       = $win.FindName('ChkComponentes')
$TextoInfoProgramas   = $win.FindName('TextoInfoProgramas')
$BtnAtualizarProgramas = $win.FindName('BtnAtualizarProgramas')
$PainelProgramas      = $win.FindName('PainelProgramas')
$TextoStatusProgramas = $win.FindName('TextoStatusProgramas')
$BtnDesinstalar       = $win.FindName('BtnDesinstalar')
$ComboDias            = $win.FindName('ComboDias')
$BtnProcurarRestos    = $win.FindName('BtnProcurarRestos')
$TextoInfoRestos      = $win.FindName('TextoInfoRestos')
$PainelRestos         = $win.FindName('PainelRestos')
$TextoStatusRestos    = $win.FindName('TextoStatusRestos')
$BtnRemoverRestos     = $win.FindName('BtnRemoverRestos')
$BtnProcurarCaches    = $win.FindName('BtnProcurarCaches')
$TextoInfoCaches      = $win.FindName('TextoInfoCaches')
$PainelCaches         = $win.FindName('PainelCaches')
$TextoStatusCaches    = $win.FindName('TextoStatusCaches')
$BtnLimparCaches      = $win.FindName('BtnLimparCaches')
$BtnAnalisarAppData   = $win.FindName('BtnAnalisarAppData')
$TextoInfoAppData     = $win.FindName('TextoInfoAppData')
$PainelAppData        = $win.FindName('PainelAppData')
$TextoStatusAppData   = $win.FindName('TextoStatusAppData')

$script:Linhas         = @{}
$script:LinhasProgramas = @()
$script:LinhasRestos    = @()
$script:LinhasCaches    = @()
$script:Programas       = @()
$script:Restos          = @()
$script:Caches          = @()
$script:CachesLiberados = [int64]0
$script:AppDataPastas   = @()
$script:LinhasAppData   = @()
$script:AppDataPorCaminho = @{}
$script:AppDataPendente = $null
$script:AppDataFilhosTemp = @()
$script:Fila            = New-Object 'System.Collections.Concurrent.ConcurrentQueue[object]'
$script:PS              = $null
$script:Ocupado         = $false
$script:LogItens        = @()

$CaixaLog.Document.Blocks.Clear()
$CaixaLog.Document.PagePadding = New-Object System.Windows.Thickness 0

# ----------------------------------------------------------------------------
# Helpers de UI
# ----------------------------------------------------------------------------

function Nova-Coluna {
    param([string]$Largura)
    $col = New-Object System.Windows.Controls.ColumnDefinition
    if ($Largura -eq '*') {
        $col.Width = New-Object System.Windows.GridLength(1, [System.Windows.GridUnitType]::Star)
    } else {
        $col.Width = [System.Windows.GridLength]::Auto
    }
    return $col
}

function Novo-Texto {
    param(
        [string]$Texto,
        [double]$Tamanho = 12,
        [string]$Cor = '',
        [string]$Peso = 'Normal'
    )
    if (-not $Cor) { $Cor = $script:CorTexto }
    $tb = New-Object System.Windows.Controls.TextBlock
    $tb.Text = $Texto
    $tb.FontSize = $Tamanho
    $tb.Foreground = Nova-Cor $Cor
    $tb.TextWrapping = 'Wrap'
    if ($Peso -eq 'SemiBold') { $tb.FontWeight = [System.Windows.FontWeights]::SemiBold }
    return $tb
}

function Novo-Cartao {
    param([double]$PadTopo = 10)
    $card = New-Object System.Windows.Controls.Border
    $card.Background = Nova-Cor $script:CorCartao
    $card.BorderBrush = Nova-Cor $script:CorBorda
    $card.BorderThickness = New-Object System.Windows.Thickness 1
    $card.CornerRadius = New-Object System.Windows.CornerRadius 8
    $card.Padding = New-Object System.Windows.Thickness 14,$PadTopo,14,$PadTopo
    $card.Margin = New-Object System.Windows.Thickness 0,0,0,7

    $borda = Nova-Cor $script:CorBorda
    $bordaHover = Nova-Cor $script:CorBordaHover
    $card.Add_MouseEnter({ param($s, $e) $s.BorderBrush = $bordaHover }.GetNewClosure())
    $card.Add_MouseLeave({ param($s, $e) $s.BorderBrush = $borda }.GetNewClosure())
    return $card
}

function Escrever-Log {
    param([string]$Texto, [string]$Cor = 'Gray')

    $hex = $script:MapaCores[$Cor]
    if (-not $hex) { $hex = $script:MapaCores['Gray'] }

    $par = New-Object System.Windows.Documents.Paragraph
    $par.Margin = New-Object System.Windows.Thickness 0
    $run = New-Object System.Windows.Documents.Run
    $run.Text = $Texto
    $run.Foreground = Nova-Cor $hex
    $par.Inlines.Add($run)
    [void]$CaixaLog.Document.Blocks.Add($par)
    $CaixaLog.ScrollToEnd()
}

function Add-Log {
    param([string]$Texto, [string]$Cor = 'Gray')
    $script:LogItens += [pscustomobject]@{ Texto = $Texto; Cor = $Cor }
    Escrever-Log -Texto $Texto -Cor $Cor
}

function Renderizar-Log {
    if (-not $CaixaLog) { return }
    $CaixaLog.Document.Blocks.Clear()
    foreach ($item in $script:LogItens) {
        Escrever-Log -Texto $item.Texto -Cor $item.Cor
    }
}

function Update-Disco {
    $disco = Get-Disco -Drive 'C:'
    if (-not $disco) { return }
    $livre = $disco.FreeSpace / 1GB
    $total = $disco.Size / 1GB
    $uso = 0
    if ($disco.Size -gt 0) { $uso = 100 * ($disco.Size - $disco.FreeSpace) / $disco.Size }
    $TextoDisco.Text = ("C:  {0:N1} GB livres de {1:N0} GB  ·  {2:N0}% em uso" -f $livre, $total, $uso)
    if ($uso -ge 90) { $TextoDisco.Foreground = Nova-Cor $script:CorPerigo }
    else { $TextoDisco.Foreground = Nova-Cor $script:CorTexto }
}

# ----------------------------------------------------------------------------
# Aba Limpeza
# ----------------------------------------------------------------------------

function Construir-Categorias {
    $PainelCategorias.Children.Clear()
    $script:Linhas.Clear()

    $mapaImpacto = @{
        'baixo'        = $script:CorVerde
        'médio'        = $script:CorAviso
        'irreversível' = $script:CorPerigo
        'reversível'   = $script:CorCyan
    }

    foreach ($nome in $Def.Keys) {
        $d = $Def[$nome]

        $card = Novo-Cartao

        $grid = New-Object System.Windows.Controls.Grid
        [void]$grid.ColumnDefinitions.Add((Nova-Coluna 'Auto'))
        [void]$grid.ColumnDefinitions.Add((Nova-Coluna '*'))
        [void]$grid.ColumnDefinitions.Add((Nova-Coluna 'Auto'))

        $chk = New-Object System.Windows.Controls.CheckBox
        $chk.IsChecked = [bool]$d.Padrao
        $chk.Margin = New-Object System.Windows.Thickness 0,0,14,0
        $chk.VerticalAlignment = 'Center'
        [System.Windows.Controls.Grid]::SetColumn($chk, 0)

        $pilha = New-Object System.Windows.Controls.StackPanel
        [System.Windows.Controls.Grid]::SetColumn($pilha, 1)

        $titulo = New-Object System.Windows.Controls.TextBlock
        $titulo.Text = $d.Titulo
        $titulo.FontSize = 13.5
        $titulo.FontWeight = [System.Windows.FontWeights]::SemiBold
        $titulo.Foreground = Nova-Cor $script:CorTexto
        $titulo.TextWrapping = 'Wrap'

        $detalhe = New-Object System.Windows.Controls.TextBlock
        $textoDetalhe = $d.Detalhe
        if ($d.Admin) { $textoDetalhe += '  ·  admin' }
        $detalhe.Text = $textoDetalhe
        $detalhe.FontSize = 11.5
        $detalhe.Foreground = Nova-Cor $script:CorMuted
        $detalhe.Margin = New-Object System.Windows.Thickness 0,3,0,0
        $detalhe.TextWrapping = 'Wrap'

        [void]$pilha.Children.Add($titulo)
        [void]$pilha.Children.Add($detalhe)

        $tamanho = New-Object System.Windows.Controls.TextBlock
        $tamanho.Text = '—'
        $tamanho.FontSize = 13.5
        $tamanho.FontWeight = [System.Windows.FontWeights]::SemiBold
        $tamanho.Foreground = Nova-Cor $script:CorAccent
        $tamanho.VerticalAlignment = 'Center'
        $tamanho.HorizontalAlignment = 'Right'
        $tamanho.TextAlignment = 'Right'
        $tamanho.MinWidth = 100

        $btnDetalhes = New-Object System.Windows.Controls.Button
        $btnDetalhes.Content = 'Ver detalhes'
        $btnDetalhes.Style = $win.FindResource('Link')
        $btnDetalhes.HorizontalAlignment = 'Right'
        $btnDetalhes.Margin = New-Object System.Windows.Thickness 0,5,0,0
        $btnDetalhes.Tag = $nome

        $colunaDir = New-Object System.Windows.Controls.StackPanel
        $colunaDir.VerticalAlignment = 'Center'
        [System.Windows.Controls.Grid]::SetColumn($colunaDir, 2)
        [void]$colunaDir.Children.Add($tamanho)
        [void]$colunaDir.Children.Add($btnDetalhes)

        $caixa = New-Object System.Windows.Controls.Border
        $caixa.Background = Nova-Cor $script:CorFundoDetalhe
        $caixa.BorderBrush = Nova-Cor $script:CorBordaDetalhe
        $caixa.BorderThickness = New-Object System.Windows.Thickness 1
        $caixa.CornerRadius = New-Object System.Windows.CornerRadius 6
        $caixa.Padding = New-Object System.Windows.Thickness 12,10,12,10
        $caixa.Margin = New-Object System.Windows.Thickness 0,10,0,0
        $caixa.Visibility = 'Collapsed'

        $conteudoDetalhes = New-Object System.Windows.Controls.StackPanel

        $corImpacto = $mapaImpacto[$d.Impacto]
        if (-not $corImpacto) { $corImpacto = $script:CorMuted }

        $linhaImpacto = Novo-Texto -Texto ("Impacto: " + $d.Impacto) -Tamanho 11 -Cor $corImpacto -Peso 'SemiBold'
        $linhaImpacto.Margin = New-Object System.Windows.Thickness 0,0,0,8

        $rotuloOque = Novo-Texto -Texto 'O QUE É' -Tamanho 10 -Cor $script:CorRotulo -Peso 'SemiBold'
        $rotuloOque.Margin = New-Object System.Windows.Thickness 0,0,0,2

        $textoOque = Novo-Texto -Texto $d.OQueE -Tamanho 12
        $textoOque.Margin = New-Object System.Windows.Thickness 0,0,0,10

        $rotuloApagar = Novo-Texto -Texto 'SE APAGAR' -Tamanho 10 -Cor $script:CorRotulo -Peso 'SemiBold'
        $rotuloApagar.Margin = New-Object System.Windows.Thickness 0,0,0,2

        $textoApagar = Novo-Texto -Texto $d.SeApagar -Tamanho 12

        [void]$conteudoDetalhes.Children.Add($linhaImpacto)
        [void]$conteudoDetalhes.Children.Add($rotuloOque)
        [void]$conteudoDetalhes.Children.Add($textoOque)
        [void]$conteudoDetalhes.Children.Add($rotuloApagar)
        [void]$conteudoDetalhes.Children.Add($textoApagar)
        $caixa.Child = $conteudoDetalhes

        $raiz = New-Object System.Windows.Controls.StackPanel
        [void]$raiz.Children.Add($grid)
        [void]$raiz.Children.Add($caixa)
        $card.Child = $raiz

        $btnDetalhes.Add_Click({
            param($remetente, $evento)
            $linha = $script:Linhas[$remetente.Tag]
            if ($null -eq $linha) { return }
            if ($linha.Detalhes.Visibility -eq [System.Windows.Visibility]::Visible) {
                $linha.Detalhes.Visibility = 'Collapsed'
                $remetente.Content = 'Ver detalhes'
            } else {
                $linha.Detalhes.Visibility = 'Visible'
                $remetente.Content = 'Ocultar detalhes'
                $linha.Detalhes.BringIntoView()
            }
        })

        [void]$grid.Children.Add($chk)
        [void]$grid.Children.Add($pilha)
        [void]$grid.Children.Add($colunaDir)

        [void]$PainelCategorias.Children.Add($card)
        $script:Linhas[$nome] = @{
            Check    = $chk
            Tamanho  = $tamanho
            Bytes    = [int64]0
            Detalhes = $caixa
            Botao    = $btnDetalhes
        }
    }
}

# ----------------------------------------------------------------------------
# Aba Programas
# ----------------------------------------------------------------------------

function Atualizar-SelecaoProgramas {
    $sel = @($script:LinhasProgramas | Where-Object { $_.Check.IsChecked -eq $true })
    [int64]$total = 0
    foreach ($l in $sel) { if ($l.Programa.Tamanho) { $total += $l.Programa.Tamanho } }

    if ($sel.Count -eq 0) {
        $TextoStatusProgramas.Text = 'O último uso vem do histórico do Windows: pode faltar para alguns programas.'
    } else {
        $TextoStatusProgramas.Text = ("{0} selecionado(s)  ·  ~{1} informado" -f $sel.Count, (Format-Tamanho $total))
    }
}

function Construir-Programas {
    param($Lista)

    $PainelProgramas.Children.Clear()
    $script:LinhasProgramas = @()

    $ordenada = @($Lista | Sort-Object `
        @{ Expression = { if ($_.UltimoUso) { $_.UltimoUso } else { [datetime]::MinValue } } }, `
        @{ Expression = { $_.Nome } })

    if ($ordenada.Count -eq 0) {
        $vazio = Novo-Texto -Texto 'Nenhum programa encontrado com esse filtro.' -Tamanho 12.5 -Cor $script:CorMuted
        $vazio.Margin = New-Object System.Windows.Thickness 4,16,0,0
        [void]$PainelProgramas.Children.Add($vazio)
        Atualizar-SelecaoProgramas
        return
    }

    foreach ($pg in $ordenada) {
        $card = Novo-Cartao -PadTopo 9

        $grid = New-Object System.Windows.Controls.Grid
        [void]$grid.ColumnDefinitions.Add((Nova-Coluna 'Auto'))
        [void]$grid.ColumnDefinitions.Add((Nova-Coluna '*'))
        [void]$grid.ColumnDefinitions.Add((Nova-Coluna 'Auto'))
        [void]$grid.ColumnDefinitions.Add((Nova-Coluna 'Auto'))

        $chk = New-Object System.Windows.Controls.CheckBox
        $chk.VerticalAlignment = 'Center'
        $chk.Margin = New-Object System.Windows.Thickness 0,0,12,0
        $chk.Tag = $pg
        $chk.Add_Checked({ Atualizar-SelecaoProgramas })
        $chk.Add_Unchecked({ Atualizar-SelecaoProgramas })
        [System.Windows.Controls.Grid]::SetColumn($chk, 0)

        $pilha = New-Object System.Windows.Controls.StackPanel
        [System.Windows.Controls.Grid]::SetColumn($pilha, 1)

        $titulo = Novo-Texto -Texto $pg.Nome -Tamanho 12.5 -Cor $script:CorTexto -Peso 'SemiBold'

        $partes = @()
        if ($pg.Editor) { $partes += $pg.Editor }
        if ($pg.Versao) { $partes += ('v' + $pg.Versao) }
        if ($pg.Componente) { $partes += 'componente' }
        $textoDetalhe = if ($partes.Count -gt 0) { $partes -join '  ·  ' } else { 'Editor não informado' }

        $detalhe = Novo-Texto -Texto $textoDetalhe -Tamanho 11 -Cor $script:CorMuted
        $detalhe.Margin = New-Object System.Windows.Thickness 0,2,0,0

        [void]$pilha.Children.Add($titulo)
        [void]$pilha.Children.Add($detalhe)

        $textoUso = 'sem dados'
        if ($pg.UltimoUso) {
            $textoUso = Format-Idade $pg.UltimoUso
            if ($pg.Usos -gt 0) { $textoUso += ("  ·  {0}x" -f $pg.Usos) }
        } elseif ($pg.Usos -gt 0) {
            $textoUso = ("{0} uso(s)" -f $pg.Usos)
        }

        $uso = Novo-Texto -Texto $textoUso -Tamanho 11.5 -Cor $script:CorMuted
        $uso.TextAlignment = 'Right'
        $uso.MinWidth = 115
        $uso.Margin = New-Object System.Windows.Thickness 12,0,16,0
        $uso.VerticalAlignment = 'Center'
        if ($pg.UltimoUso) {
            $dias = ((Get-Date) - $pg.UltimoUso).TotalDays
            if ($dias -ge 180) { $uso.Foreground = Nova-Cor $script:CorAviso }
        }
        [System.Windows.Controls.Grid]::SetColumn($uso, 2)

        $tamanho = Novo-Texto -Texto $(if ($pg.Tamanho -gt 0) { Format-Tamanho $pg.Tamanho } else { '—' }) `
            -Tamanho 12 -Cor $script:CorAccent -Peso 'SemiBold'
        $tamanho.TextAlignment = 'Right'
        $tamanho.MinWidth = 85
        $tamanho.VerticalAlignment = 'Center'
        [System.Windows.Controls.Grid]::SetColumn($tamanho, 3)

        $local = if ($pg.Local) { $pg.Local } else { 'não informado' }
        $cmd = if ($pg.Desinstalar) { $pg.Desinstalar } else { 'não registrado' }
        $card.ToolTip = ("Local: {0}`nDesinstalar: {1}`nUsos registrados: {2}" -f $local, $cmd, $pg.Usos)

        [void]$grid.Children.Add($chk)
        [void]$grid.Children.Add($pilha)
        [void]$grid.Children.Add($uso)
        [void]$grid.Children.Add($tamanho)
        $card.Child = $grid

        [void]$PainelProgramas.Children.Add($card)
        $script:LinhasProgramas += @{ Check = $chk; Programa = $pg }
    }

    Atualizar-SelecaoProgramas
}

function Aplicar-FiltroProgramas {
    if ($script:Programas.Count -eq 0) { return }

    $lista = @($script:Programas)
    if (-not $ChkComponentes.IsChecked) {
        $lista = @($lista | Where-Object { -not $_.Componente })
    }

    $agora = Get-Date
    switch ($ComboFiltro.SelectedIndex) {
        1 { $lista = @($lista | Where-Object { $_.UltimoUso -and $_.UltimoUso -lt $agora.AddDays(-90) }) }
        2 { $lista = @($lista | Where-Object { $_.UltimoUso -and $_.UltimoUso -lt $agora.AddDays(-180) }) }
        3 { $lista = @($lista | Where-Object { -not $_.UltimoUso }) }
        4 { $lista = @($lista | Where-Object { $_.Usos -ge 1 -and $_.Usos -le 5 }) }
    }

    Construir-Programas $lista
    $TextoInfoProgramas.Text = ("{0} de {1} programas" -f $lista.Count, $script:Programas.Count)
}

# ----------------------------------------------------------------------------
# Aba Restos
# ----------------------------------------------------------------------------

function Atualizar-SelecaoRestos {
    $sel = @($script:LinhasRestos | Where-Object { $_.Check.IsChecked -eq $true })
    [int64]$total = 0
    foreach ($l in $sel) { $total += $l.Resto.Bytes }

    if ($sel.Count -eq 0) {
        $TextoStatusRestos.Text = if ($script:Restos.Count -gt 0) {
            'Revise e marque o que deseja enviar para a Lixeira.'
        } else {
            'Nenhuma busca realizada.'
        }
    } else {
        $TextoStatusRestos.Text = ("{0} pasta(s)  ·  {1} serão enviadas para a Lixeira" -f $sel.Count, (Format-Tamanho $total))
    }
}

function Construir-Restos {
    param($Lista)

    $PainelRestos.Children.Clear()
    $script:LinhasRestos = @()

    $ordenada = @($Lista | Sort-Object Bytes -Descending)

    if ($ordenada.Count -eq 0) {
        $vazio = Novo-Texto -Texto 'Nenhum candidato encontrado com esse critério. Aumente o período ou reduza a exigência.' `
            -Tamanho 12.5 -Cor $script:CorMuted
        $vazio.Margin = New-Object System.Windows.Thickness 4,16,0,0
        [void]$PainelRestos.Children.Add($vazio)
        Atualizar-SelecaoRestos
        return
    }

    [int64]$total = 0
    foreach ($r in $ordenada) { $total += $r.Bytes }

    foreach ($r in $ordenada) {
        $card = Novo-Cartao -PadTopo 9

        $grid = New-Object System.Windows.Controls.Grid
        [void]$grid.ColumnDefinitions.Add((Nova-Coluna 'Auto'))
        [void]$grid.ColumnDefinitions.Add((Nova-Coluna '*'))
        [void]$grid.ColumnDefinitions.Add((Nova-Coluna 'Auto'))

        $chk = New-Object System.Windows.Controls.CheckBox
        $chk.VerticalAlignment = 'Center'
        $chk.Margin = New-Object System.Windows.Thickness 0,0,12,0
        $chk.Add_Checked({ Atualizar-SelecaoRestos })
        $chk.Add_Unchecked({ Atualizar-SelecaoRestos })
        [System.Windows.Controls.Grid]::SetColumn($chk, 0)

        $pilha = New-Object System.Windows.Controls.StackPanel
        [System.Windows.Controls.Grid]::SetColumn($pilha, 1)

        $titulo = Novo-Texto -Texto $r.Nome -Tamanho 12.5 -Cor $script:CorTexto -Peso 'SemiBold'

        $detalhe = Novo-Texto -Texto $r.Caminho -Tamanho 11 -Cor $script:CorMuted
        $detalhe.Margin = New-Object System.Windows.Thickness 0,2,0,0

        $corMotivo = if ($r.Origem -eq 'Dados do aplicativo') { $script:CorAviso } else { $script:CorMuted }
        $motivo = Novo-Texto -Texto ("{0}  ·  {1} sem alteração" -f $r.Origem, (Format-Idade $r.UltimaAlteracao)) `
            -Tamanho 10.5 -Cor $corMotivo
        $motivo.Margin = New-Object System.Windows.Thickness 0,3,0,0

        [void]$pilha.Children.Add($titulo)
        [void]$pilha.Children.Add($detalhe)
        [void]$pilha.Children.Add($motivo)

        $tamanho = Novo-Texto -Texto (Format-Tamanho $r.Bytes) -Tamanho 12 -Cor $script:CorAccent -Peso 'SemiBold'
        $tamanho.TextAlignment = 'Right'
        $tamanho.HorizontalAlignment = 'Right'
        $tamanho.MinWidth = 95

        $btnAbrir = New-Object System.Windows.Controls.Button
        $btnAbrir.Content = 'Abrir pasta'
        $btnAbrir.Style = $win.FindResource('Link')
        $btnAbrir.HorizontalAlignment = 'Right'
        $btnAbrir.Margin = New-Object System.Windows.Thickness 0,5,0,0
        $btnAbrir.Tag = $r.Caminho
        $btnAbrir.Add_Click({
            param($remetente, $evento)
            if (Test-Path -LiteralPath $remetente.Tag) {
                Start-Process -FilePath 'explorer.exe' -ArgumentList $remetente.Tag
            }
        })

        $colunaDir = New-Object System.Windows.Controls.StackPanel
        $colunaDir.VerticalAlignment = 'Center'
        [System.Windows.Controls.Grid]::SetColumn($colunaDir, 2)
        [void]$colunaDir.Children.Add($tamanho)
        [void]$colunaDir.Children.Add($btnAbrir)

        [void]$grid.Children.Add($chk)
        [void]$grid.Children.Add($pilha)
        [void]$grid.Children.Add($colunaDir)
        $card.Child = $grid

        [void]$PainelRestos.Children.Add($card)
        $script:LinhasRestos += @{ Check = $chk; Resto = $r }
    }

    $TextoInfoRestos.Text = ("{0} pasta(s)  ·  {1}" -f $ordenada.Count, (Format-Tamanho $total))
    Atualizar-SelecaoRestos
}

# ----------------------------------------------------------------------------
# Aba Caches
# ----------------------------------------------------------------------------

function Atualizar-Selecao-Caches {
    $sel = @($script:LinhasCaches | Where-Object { $_.Check.IsChecked -eq $true })
    [int64]$total = 0
    foreach ($l in $sel) { $total += $l.Cache.Bytes }

    if ($sel.Count -eq 0) {
        if ($script:Caches.Count -gt 0) {
            $TextoStatusCaches.Text = 'Marque os caches que deseja limpar. Eles são recriados pelos programas.'
        } else {
            $TextoStatusCaches.Text = 'Clique em Procurar caches.'
        }
    } else {
        $TextoStatusCaches.Text = ("{0} cache(s)  ·  {1} serão apagados" -f $sel.Count, (Format-Tamanho $total))
    }
}

function Construir-Caches {
    param($Lista)

    $PainelCaches.Children.Clear()
    $script:LinhasCaches = @()

    $ordenada = @($Lista | Sort-Object Bytes -Descending)

    if ($ordenada.Count -eq 0) {
        $vazio = Novo-Texto -Texto 'Nenhum cache acima de 20 MB encontrado. Programas sem cache conhecido não aparecem aqui.' `
            -Tamanho 12.5 -Cor $script:CorMuted
        $vazio.Margin = New-Object System.Windows.Thickness 4,16,0,0
        [void]$PainelCaches.Children.Add($vazio)
        $TextoInfoCaches.Text = '0 cache(s)'
        Atualizar-Selecao-Caches
        return
    }

    [int64]$total = 0
    foreach ($c in $ordenada) { $total += $c.Bytes }

    foreach ($c in $ordenada) {
        $card = Novo-Cartao -PadTopo 9

        $grid = New-Object System.Windows.Controls.Grid
        [void]$grid.ColumnDefinitions.Add((Nova-Coluna 'Auto'))
        [void]$grid.ColumnDefinitions.Add((Nova-Coluna '*'))
        [void]$grid.ColumnDefinitions.Add((Nova-Coluna 'Auto'))

        $chk = New-Object System.Windows.Controls.CheckBox
        $chk.VerticalAlignment = 'Center'
        $chk.Margin = New-Object System.Windows.Thickness 0,0,12,0
        $chk.Add_Checked({ Atualizar-Selecao-Caches })
        $chk.Add_Unchecked({ Atualizar-Selecao-Caches })
        [System.Windows.Controls.Grid]::SetColumn($chk, 0)

        $pilha = New-Object System.Windows.Controls.StackPanel
        [System.Windows.Controls.Grid]::SetColumn($pilha, 1)

        $titulo = Novo-Texto -Texto $c.Aplicativo -Tamanho 12.5 -Cor $script:CorTexto -Peso 'SemiBold'

        $caminhoTb = Novo-Texto -Texto $c.Caminho -Tamanho 11 -Cor $script:CorMuted
        $caminhoTb.Margin = New-Object System.Windows.Thickness 0,2,0,0

        $textoTipo = $c.Tipo
        if ($c.EmUso) { $textoTipo += '  ·  em uso — feche o app para liberar tudo' }
        $corTipo = if ($c.EmUso) { $script:CorAviso } else { $script:CorMuted }
        $tipoTb = Novo-Texto -Texto $textoTipo -Tamanho 10.5 -Cor $corTipo
        $tipoTb.Margin = New-Object System.Windows.Thickness 0,3,0,0

        [void]$pilha.Children.Add($titulo)
        [void]$pilha.Children.Add($caminhoTb)
        [void]$pilha.Children.Add($tipoTb)

        $tamanho = Novo-Texto -Texto (Format-Tamanho $c.Bytes) -Tamanho 12 -Cor $script:CorAccent -Peso 'SemiBold'
        $tamanho.TextAlignment = 'Right'
        $tamanho.HorizontalAlignment = 'Right'
        $tamanho.MinWidth = 95

        $btnAbrir = New-Object System.Windows.Controls.Button
        $btnAbrir.Content = 'Abrir pasta'
        $btnAbrir.Style = $win.FindResource('Link')
        $btnAbrir.HorizontalAlignment = 'Right'
        $btnAbrir.Margin = New-Object System.Windows.Thickness 0,5,0,0
        $btnAbrir.Tag = $c.Caminho
        $btnAbrir.Add_Click({
            param($remetente, $evento)
            if (Test-Path -LiteralPath $remetente.Tag) {
                Start-Process -FilePath 'explorer.exe' -ArgumentList $remetente.Tag
            }
        })

        $colunaDir = New-Object System.Windows.Controls.StackPanel
        $colunaDir.VerticalAlignment = 'Center'
        [System.Windows.Controls.Grid]::SetColumn($colunaDir, 2)
        [void]$colunaDir.Children.Add($tamanho)
        [void]$colunaDir.Children.Add($btnAbrir)

        [void]$grid.Children.Add($chk)
        [void]$grid.Children.Add($pilha)
        [void]$grid.Children.Add($colunaDir)
        $card.Child = $grid

        [void]$PainelCaches.Children.Add($card)
        $script:LinhasCaches += @{ Check = $chk; Cache = $c }
    }

    $TextoInfoCaches.Text = ("{0} cache(s)  ·  {1}" -f $ordenada.Count, (Format-Tamanho $total))
    Atualizar-Selecao-Caches
}

function Iniciar-BuscaCaches {
    if ($script:Ocupado) { return }

    $PainelCaches.Children.Clear()
    $script:LinhasCaches = @()
    $script:Caches = @()
    $TextoInfoCaches.Text = 'Analisando...'

    Set-Ocupado $true 'Procurando caches de programas...'
    Add-Log 'Procurando caches de programas...' 'Cyan'

    $corpo = {
        param($corePath, $fila)
        . $corePath
        Get-CachesProgramas | ForEach-Object {
            $fila.Enqueue(@{ Tipo = 'cacheItem'; Item = $_ })
        }
        $fila.Enqueue(@{ Tipo = 'cachesFim' })
    }

    Iniciar-Runspace $corpo @($script:CorePath, $script:Fila)
}

function Iniciar-LimpezaCaches {
    if ($script:Ocupado) { return }

    $sel = @($script:LinhasCaches | Where-Object { $_.Check.IsChecked -eq $true })
    if ($sel.Count -eq 0) {
        [System.Windows.MessageBox]::Show($win, 'Marque ao menos um cache.',
            'Nada selecionado', 'OK', 'Information') | Out-Null
        return
    }

    [int64]$total = 0
    foreach ($l in $sel) { $total += $l.Cache.Bytes }

    $emUso = @($sel | Where-Object { $_.Cache.EmUso } |
               ForEach-Object { $_.Cache.Aplicativo } | Select-Object -Unique)
    $aviso = ''
    if ($emUso.Count -gt 0) {
        $aviso = "`n`nEm uso agora: $($emUso -join ', '). Feche para liberar tudo."
    }

    $texto = ("{0} cache(s), {1}, serão apagados em definitivo.`n`n" +
              "Caches são recriados automaticamente pelos programas; documentos, " +
              "projetos, saves e modelos não são afetados.{2}`n`nContinuar?") -f `
              $sel.Count, (Format-Tamanho $total), $aviso

    $resposta = [System.Windows.MessageBox]::Show($win, $texto, 'Limpar caches',
        [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning)

    if ($resposta -ne [System.Windows.MessageBoxResult]::Yes) {
        Add-Log 'Limpeza de caches cancelada.' 'Yellow'
        return
    }

    $caminhos = @($sel | ForEach-Object { $_.Cache.Caminho })
    $script:CachesLiberados = [int64]0

    Set-Ocupado $true 'Limpando caches...'

    $corpo = {
        param($corePath, $fila, $caminhos)
        . $corePath
        foreach ($c in $caminhos) {
            $fila.Enqueue(@{ Tipo = 'status'; Texto = ("Limpando: " + (Split-Path -Leaf $c)) })
            try {
                $r = Clear-CachePrograma -Caminho $c
                $fila.Enqueue(@{
                    Tipo       = 'cacheLimpo'
                    Caminho    = $c
                    Bytes      = [int64]$r.Bytes
                    Bloqueados = [int]$r.Bloqueados
                })
            } catch {
                $fila.Enqueue(@{ Tipo = 'log'; Texto = ("  Falhou (" + $c + "): " + $_.Exception.Message); Cor = 'Red' })
            }
        }
        $fila.Enqueue(@{ Tipo = 'cachesLimpezaFim' })
    }

    Iniciar-Runspace $corpo @($script:CorePath, $script:Fila, $caminhos)
}

# ----------------------------------------------------------------------------
# Aba AppData
# ----------------------------------------------------------------------------

function Construir-FilhosAppData {
    param($Linha, $Itens)

    $Linha.Conteudo.Children.Clear()
    $ordenados = @($Itens | Sort-Object Bytes -Descending)
    $mostrar = @($ordenados | Select-Object -First 20)

    $cabecalho = Novo-Texto -Texto 'Maiores itens nesta pasta' -Tamanho 10 -Cor $script:CorRotulo -Peso 'SemiBold'
    $cabecalho.Margin = New-Object System.Windows.Thickness 0,0,0,6
    [void]$Linha.Conteudo.Children.Add($cabecalho)

    if ($mostrar.Count -eq 0) {
        $vazio = Novo-Texto -Texto 'Nenhum item acima de 1 MB.' -Tamanho 11.5 -Cor $script:CorMuted
        [void]$Linha.Conteudo.Children.Add($vazio)
        return
    }

    foreach ($item in $mostrar) {
        $grid = New-Object System.Windows.Controls.Grid
        [void]$grid.ColumnDefinitions.Add((Nova-Coluna '*'))
        [void]$grid.ColumnDefinitions.Add((Nova-Coluna 'Auto'))
        $grid.Margin = New-Object System.Windows.Thickness 0,3,0,3

        $nome = Novo-Texto -Texto $item.Nome -Tamanho 11.5 -Cor $script:CorTexto
        $nome.TextTrimming = 'CharacterEllipsis'
        $nome.VerticalAlignment = 'Center'
        [System.Windows.Controls.Grid]::SetColumn($nome, 0)

        $tam = Novo-Texto -Texto (Format-Tamanho $item.Bytes) -Tamanho 11.5 -Cor $script:CorMuted
        $tam.TextAlignment = 'Right'
        $tam.MinWidth = 85
        $tam.Margin = New-Object System.Windows.Thickness 12,0,0,0
        $tam.VerticalAlignment = 'Center'
        [System.Windows.Controls.Grid]::SetColumn($tam, 1)

        [void]$grid.Children.Add($nome)
        [void]$grid.Children.Add($tam)
        [void]$Linha.Conteudo.Children.Add($grid)
    }

    if ($ordenados.Count -gt $mostrar.Count) {
        $nota = Novo-Texto -Texto ("Mostrando os 20 maiores de {0} itens." -f $ordenados.Count) `
            -Tamanho 10.5 -Cor $script:CorMuted
        $nota.Margin = New-Object System.Windows.Thickness 0,6,0,0
        [void]$Linha.Conteudo.Children.Add($nota)
    }
}

function Construir-AppData {
    param($Lista)

    $PainelAppData.Children.Clear()
    $script:LinhasAppData = @()
    $script:AppDataPorCaminho = @{}

    $ordenada = @($Lista | Sort-Object Bytes -Descending)

    if ($ordenada.Count -eq 0) {
        $vazio = Novo-Texto -Texto 'Nenhuma pasta acima de 25 MB encontrada. Clique em Analisar AppData.' `
            -Tamanho 12.5 -Cor $script:CorMuted
        $vazio.Margin = New-Object System.Windows.Thickness 4,16,0,0
        [void]$PainelAppData.Children.Add($vazio)
        $TextoInfoAppData.Text = '0 pasta(s)'
        return
    }

    [int64]$total = 0
    foreach ($p in $ordenada) { $total += $p.Bytes }

    foreach ($pasta in $ordenada) {
        $card = Novo-Cartao -PadTopo 9

        $grid = New-Object System.Windows.Controls.Grid
        [void]$grid.ColumnDefinitions.Add((Nova-Coluna '*'))
        [void]$grid.ColumnDefinitions.Add((Nova-Coluna 'Auto'))

        $pilha = New-Object System.Windows.Controls.StackPanel
        [System.Windows.Controls.Grid]::SetColumn($pilha, 0)

        $titulo = Novo-Texto -Texto $pasta.Nome -Tamanho 12.5 -Cor $script:CorTexto -Peso 'SemiBold'

        $caminhoTb = Novo-Texto -Texto $pasta.Caminho -Tamanho 11 -Cor $script:CorMuted
        $caminhoTb.Margin = New-Object System.Windows.Thickness 0,2,0,0

        $metaTexto = ("{0}  ·  alterado {1}" -f $pasta.Raiz, (Format-Idade $pasta.UltimaAlteracao))
        if ($pasta.Rotulo) { $metaTexto += ("  ·  {0}" -f $pasta.Rotulo) }
        $corMeta = if ($pasta.Rotulo -eq 'sem app identificado') { $script:CorAviso } else { $script:CorMuted }
        $meta = Novo-Texto -Texto $metaTexto -Tamanho 10.5 -Cor $corMeta
        $meta.Margin = New-Object System.Windows.Thickness 0,3,0,0

        [void]$pilha.Children.Add($titulo)
        [void]$pilha.Children.Add($caminhoTb)
        [void]$pilha.Children.Add($meta)

        $tamanho = Novo-Texto -Texto (Format-Tamanho $pasta.Bytes) -Tamanho 12 -Cor $script:CorAccent -Peso 'SemiBold'
        $tamanho.TextAlignment = 'Right'
        $tamanho.HorizontalAlignment = 'Right'
        $tamanho.VerticalAlignment = 'Top'
        $tamanho.MinWidth = 95
        [System.Windows.Controls.Grid]::SetColumn($tamanho, 1)

        [void]$grid.Children.Add($pilha)
        [void]$grid.Children.Add($tamanho)

        $links = New-Object System.Windows.Controls.StackPanel
        $links.Orientation = 'Horizontal'
        $links.Margin = New-Object System.Windows.Thickness 0,8,0,0

        $btnConteudo = New-Object System.Windows.Controls.Button
        $btnConteudo.Content = 'Ver conteúdo'
        $btnConteudo.Style = $win.FindResource('Link')
        $btnConteudo.Tag = $pasta.Caminho

        $btnAbrir = New-Object System.Windows.Controls.Button
        $btnAbrir.Content = 'Abrir pasta'
        $btnAbrir.Style = $win.FindResource('Link')
        $btnAbrir.Tag = $pasta.Caminho
        $btnAbrir.Margin = New-Object System.Windows.Thickness 14,0,0,0

        [void]$links.Children.Add($btnConteudo)
        [void]$links.Children.Add($btnAbrir)

        $caixa = New-Object System.Windows.Controls.Border
        $caixa.Background = Nova-Cor $script:CorFundoDetalhe
        $caixa.BorderBrush = Nova-Cor $script:CorBordaDetalhe
        $caixa.BorderThickness = New-Object System.Windows.Thickness 1
        $caixa.CornerRadius = New-Object System.Windows.CornerRadius 6
        $caixa.Padding = New-Object System.Windows.Thickness 12,10,12,10
        $caixa.Margin = New-Object System.Windows.Thickness 0,10,0,0
        $caixa.Visibility = 'Collapsed'

        $conteudo = New-Object System.Windows.Controls.StackPanel
        $caixa.Child = $conteudo

        $raiz = New-Object System.Windows.Controls.StackPanel
        [void]$raiz.Children.Add($grid)
        [void]$raiz.Children.Add($links)
        [void]$raiz.Children.Add($caixa)
        $card.Child = $raiz

        $linha = @{
            Pasta     = $pasta
            Botao     = $btnConteudo
            Painel    = $caixa
            Conteudo  = $conteudo
            Carregado = $false
        }

        $script:LinhasAppData += $linha
        $script:AppDataPorCaminho[$pasta.Caminho] = $linha

        $btnConteudo.Add_Click({
            param($remetente, $evento)
            $l = $script:AppDataPorCaminho[$remetente.Tag]
            if ($l) { Iniciar-ConteudoAppData -Linha $l }
        })

        $btnAbrir.Add_Click({
            param($remetente, $evento)
            if (Test-Path -LiteralPath $remetente.Tag) {
                Start-Process -FilePath 'explorer.exe' -ArgumentList $remetente.Tag
            }
        })

        [void]$PainelAppData.Children.Add($card)
    }

    $TextoInfoAppData.Text = ("{0} pasta(s)  ·  {1}" -f $ordenada.Count, (Format-Tamanho $total))
    $TextoStatusAppData.Text = 'Clique em Ver conteúdo para abrir uma pasta. Para limpar, use Caches ou Restos.'
}

function Iniciar-ConteudoAppData {
    param($Linha)

    if ($script:Ocupado) { return }

    if ($Linha.Carregado) {
        if ($Linha.Painel.Visibility -eq [System.Windows.Visibility]::Visible) {
            $Linha.Painel.Visibility = 'Collapsed'
            $Linha.Botao.Content = 'Ver conteúdo'
        } else {
            $Linha.Painel.Visibility = 'Visible'
            $Linha.Botao.Content = 'Ocultar conteúdo'
        }
        return
    }

    $script:AppDataPendente = $Linha
    $script:AppDataFilhosTemp = @()
    $Linha.Botao.Content = 'Calculando...'
    $Linha.Botao.IsEnabled = $false

    Set-Ocupado $true ("Medindo: " + $Linha.Pasta.Nome)

    $corpo = {
        param($corePath, $fila, $caminho)
        . $corePath
        Get-AppDataConteudo -Caminho $caminho | ForEach-Object {
            $fila.Enqueue(@{ Tipo = 'appdataFilho'; Item = $_ })
        }
        $fila.Enqueue(@{ Tipo = 'appdataConteudoFim' })
    }

    Iniciar-Runspace $corpo @($script:CorePath, $script:Fila, $Linha.Pasta.Caminho)
}

function Iniciar-AnaliseAppData {
    if ($script:Ocupado) { return }

    $PainelAppData.Children.Clear()
    $script:LinhasAppData = @()
    $script:AppDataPastas = @()
    $TextoInfoAppData.Text = 'Analisando...'

    Set-Ocupado $true 'Analisando o AppData (pode levar alguns minutos)...'
    Add-Log 'Analisando o AppData...' 'Cyan'

    $corpo = {
        param($corePath, $fila)
        . $corePath
        Get-AppDataResumo | ForEach-Object {
            $fila.Enqueue(@{ Tipo = 'appdataItem'; Item = $_ })
        }
        $fila.Enqueue(@{ Tipo = 'appdataFim' })
    }

    Iniciar-Runspace $corpo @($script:CorePath, $script:Fila)
}

# ----------------------------------------------------------------------------
# Trabalho em segundo plano
# ----------------------------------------------------------------------------

function Set-Ocupado {
    param([bool]$Valor, [string]$Status)
    $script:Ocupado = $Valor

    foreach ($botao in @($BtnAnalisar, $BtnLimpar, $BtnRecomendados, $BtnDesmarcar,
                        $BtnAtualizarProgramas, $BtnDesinstalar,
                        $BtnProcurarRestos, $BtnRemoverRestos,
                        $BtnProcurarCaches, $BtnLimparCaches, $BtnAnalisarAppData)) {
        if ($botao) { $botao.IsEnabled = -not $Valor }
    }

    if ($Valor) {
        $Barra.Visibility = 'Visible'
        if ($Status) { $TextoStatusGlobal.Text = $Status }
    } else {
        $Barra.Visibility = 'Collapsed'
    }
}

function Finalizar-Trabalho {
    if ($script:PS) {
        $erros = @($script:PS.Streams.Error)
        foreach ($erro in ($erros | Select-Object -First 3)) {
            Add-Log ("  " + $erro.ToString()) 'Red'
        }
        try { $script:PS.Dispose() } catch { }
        $script:PS = $null
    }
}

function Iniciar-Runspace {
    param([scriptblock]$Corpo, [object[]]$Argumentos)
    $script:PS = [PowerShell]::Create()
    [void]$script:PS.AddScript($Corpo.ToString())
    foreach ($a in $Argumentos) { [void]$script:PS.AddArgument($a) }
    $script:Handle = $script:PS.BeginInvoke()
}

function Iniciar-Analise {
    if ($script:Ocupado) { return }
    Set-Ocupado $true 'Medindo o que pode ser liberado...'

    foreach ($nome in $Def.Keys) {
        $script:Linhas[$nome].Tamanho.Text = '…'
        $script:Linhas[$nome].Bytes = [int64]0
    }

    $corpo = {
        param($corePath, $fila, $nomes)
        . $corePath
        foreach ($n in $nomes) {
            [int64]$bytes = 0
            try { $bytes = Get-CategoriaTamanho -Nome $n } catch { $bytes = 0 }
            $fila.Enqueue(@{ Tipo = 'tamanho'; Nome = $n; Bytes = $bytes })
        }
        $fila.Enqueue(@{ Tipo = 'analiseFim' })
    }

    Iniciar-Runspace $corpo @($script:CorePath, $script:Fila, @($Def.Keys))
}

function Iniciar-Limpeza {
    param([string[]]$Nomes)

    if ($script:Ocupado -or $Nomes.Count -eq 0) { return }

    $log = Join-Path $script:BaseDir ("limpeza-gui-{0}.log" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
    Add-Log ("Iniciando limpeza de {0} categoria(s)..." -f $Nomes.Count) 'Cyan'
    Set-Ocupado $true 'Limpando...'

    $corpo = {
        param($corePath, $fila, $nomes, $dias, $logPath)
        . $corePath
        $script:LogFile = $logPath
        $script:OnLog = {
            param($mensagem, $cor)
            $fila.Enqueue(@{ Tipo = 'log'; Texto = $mensagem; Cor = $cor })
        }

        [int64]$total = 0
        foreach ($n in $nomes) {
            $fila.Enqueue(@{ Tipo = 'status'; Texto = ("Limpando: " + $n + "...") })
            [int64]$bytes = 0
            try {
                $bytes = Invoke-LimpezaCategoria -Nome $n -DiasMinimos $dias
            } catch {
                $fila.Enqueue(@{ Tipo = 'log'; Texto = ("  Falhou: " + $_.Exception.Message); Cor = 'Red' })
            }
            $total += $bytes
            $fila.Enqueue(@{ Tipo = 'limpo'; Nome = $n; Bytes = $bytes })
        }
        $fila.Enqueue(@{ Tipo = 'fim'; Total = $total; Livre = (Get-EspacoLivre -Drive 'C:') })
    }

    Iniciar-Runspace $corpo @($script:CorePath, $script:Fila, $Nomes, 1, $log)
}

function Iniciar-LeituraProgramas {
    if ($script:Ocupado) { return }

    Set-Ocupado $true 'Lendo programas instalados e estimando o último uso...'
    $TextoInfoProgramas.Text = 'Carregando...'

    $corpo = {
        param($corePath, $fila)
        . $corePath
        $lista = @(Get-ProgramasComUso)
        $fila.Enqueue(@{ Tipo = 'programas'; Lista = $lista })
        $fila.Enqueue(@{ Tipo = 'programasFim' })
    }

    Iniciar-Runspace $corpo @($script:CorePath, $script:Fila)
}

function Iniciar-Desinstalacao {
    if ($script:Ocupado) { return }

    $sel = @($script:LinhasProgramas | Where-Object { $_.Check.IsChecked -eq $true } |
             ForEach-Object { $_.Programa })

    if ($sel.Count -eq 0) {
        [System.Windows.MessageBox]::Show($win, 'Marque ao menos um programa.',
            'Nada selecionado', 'OK', 'Information') | Out-Null
        return
    }

    $lista = ($sel | Select-Object -First 15 | ForEach-Object { '  • ' + $_.Nome }) -join "`n"
    if ($sel.Count -gt 15) { $lista += "`n  ... e mais $($sel.Count - 15)" }

    $texto = "Os desinstaladores abaixo serão abertos, um por vez:`n`n$lista`n`n" +
             "Cada programa abre sua própria janela: conclua ou cancele em cada uma.`n" +
             "Nenhum comando é executado em modo silencioso.`n`nContinuar?"

    $resposta = [System.Windows.MessageBox]::Show($win, $texto, 'Desinstalar programas',
        [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning)

    if ($resposta -ne [System.Windows.MessageBoxResult]::Yes) {
        Add-Log 'Desinstalação cancelada.' 'Yellow'
        return
    }

    Set-Ocupado $true 'Desinstalando...'
    Add-Log ("Abrindo {0} desinstalador(es)..." -f $sel.Count) 'Cyan'

    $corpo = {
        param($corePath, $fila, $programas)
        . $corePath
        $script:OnLog = {
            param($mensagem, $cor)
            $fila.Enqueue(@{ Tipo = 'log'; Texto = $mensagem; Cor = $cor })
        }

        foreach ($p in $programas) {
            $fila.Enqueue(@{ Tipo = 'status'; Texto = ("Desinstalando: " + $p.Nome) })
            try {
                Uninstall-Programa -Programa $p
                $fila.Enqueue(@{ Tipo = 'log'; Texto = ("  Solicitado: " + $p.Nome); Cor = 'Green' })
            } catch {
                $fila.Enqueue(@{ Tipo = 'log'; Texto = ("  Falhou (" + $p.Nome + "): " + $_.Exception.Message); Cor = 'Red' })
            }
        }
        $fila.Enqueue(@{ Tipo = 'desinstalarFim' })
    }

    Iniciar-Runspace $corpo @($script:CorePath, $script:Fila, $sel)
}

function Iniciar-BuscaRestos {
    if ($script:Ocupado) { return }

    $dias = @(7, 14, 30, 90, 180)[$ComboDias.SelectedIndex]

    $PainelRestos.Children.Clear()
    $script:LinhasRestos = @()
    $script:Restos = @()
    $TextoInfoRestos.Text = 'Analisando...'

    Set-Ocupado $true 'Procurando pastas sem programa correspondente...'
    Add-Log ("Procurando restos (sem alteração há {0} dias)..." -f $dias) 'Cyan'

    $corpo = {
        param($corePath, $fila, $dias)
        . $corePath
        $script:Marca = Get-Date

        Get-RestosProgramas -DiasMinimos $dias -AoAnalisar {
            param($caminho)
            $agora = Get-Date
            if (($agora - $script:Marca).TotalMilliseconds -gt 500) {
                $script:Marca = $agora
                $fila.Enqueue(@{ Tipo = 'status'; Texto = ("Analisando: " + (Split-Path -Leaf $caminho)) })
            }
        } | ForEach-Object {
            $fila.Enqueue(@{ Tipo = 'resto'; Item = $_ })
        }

        $fila.Enqueue(@{ Tipo = 'restosFim' })
    }

    Iniciar-Runspace $corpo @($script:CorePath, $script:Fila, $dias)
}

function Iniciar-RemocaoRestos {
    if ($script:Ocupado) { return }

    $sel = @($script:LinhasRestos | Where-Object { $_.Check.IsChecked -eq $true })
    if ($sel.Count -eq 0) {
        [System.Windows.MessageBox]::Show($win, 'Marque ao menos uma pasta.',
            'Nada selecionado', 'OK', 'Information') | Out-Null
        return
    }

    [int64]$total = 0
    foreach ($l in $sel) { $total += $l.Resto.Bytes }

    $texto = ("{0} pasta(s), {1}, serão enviadas para a Lixeira.`n`n" +
              "Você pode restaurar pela Lixeira se algo for removido por engano.`n" +
              "Confira o conteúdo com 'Abrir pasta' antes de continuar.`n`nContinuar?") -f `
              $sel.Count, (Format-Tamanho $total)

    $resposta = [System.Windows.MessageBox]::Show($win, $texto, 'Enviar para a Lixeira',
        [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Warning)

    if ($resposta -ne [System.Windows.MessageBoxResult]::Yes) {
        Add-Log 'Remoção de restos cancelada.' 'Yellow'
        return
    }

    $caminhos = @($sel | ForEach-Object { $_.Resto.Caminho })
    Set-Ocupado $true 'Enviando para a Lixeira...'

    $corpo = {
        param($corePath, $fila, $caminhos)
        . $corePath
        $script:OnLog = {
            param($mensagem, $cor)
            $fila.Enqueue(@{ Tipo = 'log'; Texto = $mensagem; Cor = $cor })
        }

        foreach ($c in $caminhos) {
            $fila.Enqueue(@{ Tipo = 'status'; Texto = ("Removendo: " + (Split-Path -Leaf $c)) })
            try {
                Remove-Resto -Caminho $c
                $fila.Enqueue(@{ Tipo = 'restoRemovido'; Caminho = $c })
            } catch {
                $fila.Enqueue(@{ Tipo = 'log'; Texto = ("  Falhou (" + $c + "): " + $_.Exception.Message); Cor = 'Red' })
            }
        }

        $fila.Enqueue(@{ Tipo = 'restosRemocaoFim' })
    }

    Iniciar-Runspace $corpo @($script:CorePath, $script:Fila, $caminhos)
}

function Processar-Fila {
    [object]$msg = $null
    while ($script:Fila.TryDequeue([ref]$msg)) {

        switch ($msg.Tipo) {

            'log' {
                Add-Log $msg.Texto $msg.Cor
            }

            'status' {
                $TextoStatusGlobal.Text = $msg.Texto
            }

            'tamanho' {
                $linha = $script:Linhas[$msg.Nome]
                if ($linha) {
                    $linha.Bytes = [int64]$msg.Bytes
                    $linha.Tamanho.Text = Format-Tamanho $msg.Bytes
                    if ($msg.Bytes -ge 1GB) { $linha.Tamanho.Foreground = Nova-Cor $script:CorAccent }
                    elseif ($msg.Bytes -eq 0) { $linha.Tamanho.Foreground = Nova-Cor $script:CorMuted }
                    else { $linha.Tamanho.Foreground = Nova-Cor $script:CorTexto }
                }
            }

            'analiseFim' {
                Finalizar-Trabalho
                Set-Ocupado $false
                $TextoStatusGlobal.Text = 'Análise concluída. Revise e clique em Limpar selecionados.'

                if ($Abas.SelectedIndex -eq 1 -and $script:Programas.Count -eq 0) {
                    Iniciar-LeituraProgramas
                }
            }

            'fim' {
                Add-Log ("Total estimado liberado: {0}" -f (Format-Tamanho $msg.Total)) 'Green'
                Add-Log ("Espaço livre em C: agora: {0}" -f (Format-Tamanho $msg.Livre)) 'Green'
                Add-Log 'Atualizando as medições...' 'DarkGray'
                Finalizar-Trabalho
                Update-Disco
                Set-Ocupado $false
                Iniciar-Analise
            }

            'programas' {
                $script:Programas = @($msg.Lista)
                Aplicar-FiltroProgramas
            }

            'programasFim' {
                Finalizar-Trabalho
                Set-Ocupado $false
                $TextoStatusGlobal.Text = ("{0} programas instalados lidos." -f $script:Programas.Count)
            }

            'desinstalarFim' {
                Finalizar-Trabalho
                Set-Ocupado $false
                Add-Log 'Desinstaladores concluídos. Atualizando a lista...' 'DarkGray'
                Update-Disco
                Iniciar-LeituraProgramas
            }

            'resto' {
                $script:Restos += $msg.Item
                $TextoInfoRestos.Text = ("{0} candidato(s) encontrados..." -f $script:Restos.Count)
            }

            'restosFim' {
                Finalizar-Trabalho
                Construir-Restos $script:Restos
                Set-Ocupado $false
                $TextoStatusGlobal.Text = ("Busca concluída: {0} candidato(s)." -f $script:Restos.Count)
                Add-Log ("Busca de restos concluída: {0} pasta(s)." -f $script:Restos.Count) 'Green'
            }

            'restoRemovido' {
                Add-Log ("  Enviado para a Lixeira: " + $msg.Caminho) 'Green'
                $script:Restos = @($script:Restos | Where-Object { $_.Caminho -ne $msg.Caminho })
            }

            'restosRemocaoFim' {
                Finalizar-Trabalho
                Construir-Restos $script:Restos
                Set-Ocupado $false
                Update-Disco
                $TextoStatusGlobal.Text = 'Remoção concluída. Os itens estão na Lixeira.'
            }

            'cacheItem' {
                $script:Caches += $msg.Item
                $TextoInfoCaches.Text = ("{0} cache(s) encontrados..." -f $script:Caches.Count)
            }

            'cachesFim' {
                Finalizar-Trabalho
                Construir-Caches $script:Caches
                Set-Ocupado $false

                [int64]$total = 0
                foreach ($c in $script:Caches) { $total += $c.Bytes }
                $TextoStatusGlobal.Text = ("Caches encontrados: {0}  ·  {1}" -f $script:Caches.Count, (Format-Tamanho $total))
                Add-Log ("Caches encontrados: {0} pasta(s), {1}." -f $script:Caches.Count, (Format-Tamanho $total)) 'Green'
            }

            'cacheLimpo' {
                $script:CachesLiberados += [int64]$msg.Bytes
                $extra = ''
                if ($msg.Bloqueados -gt 0) {
                    $extra = (" ({0} arquivo(s) em uso)" -f $msg.Bloqueados)
                }
                Add-Log ("  Cache limpo: {0}{1}" -f (Format-Tamanho $msg.Bytes), $extra) 'Green'
            }

            'cachesLimpezaFim' {
                Finalizar-Trabalho
                Set-Ocupado $false
                Update-Disco
                Add-Log ("Total liberado dos caches: {0}" -f (Format-Tamanho $script:CachesLiberados)) 'Green'
                Add-Log 'Atualizando a lista de caches...' 'DarkGray'
                Iniciar-BuscaCaches
            }

            'appdataItem' {
                $script:AppDataPastas += $msg.Item
                $TextoInfoAppData.Text = ("{0} pasta(s) analisadas..." -f $script:AppDataPastas.Count)
            }

            'appdataFim' {
                Finalizar-Trabalho
                Construir-AppData $script:AppDataPastas
                Set-Ocupado $false

                [int64]$total = 0
                foreach ($p in $script:AppDataPastas) { $total += $p.Bytes }
                $TextoStatusGlobal.Text = ("AppData: {0} pasta(s)  ·  {1}" -f $script:AppDataPastas.Count, (Format-Tamanho $total))
                Add-Log ("AppData analisado: {0} pasta(s), {1}." -f $script:AppDataPastas.Count, (Format-Tamanho $total)) 'Green'
            }

            'appdataFilho' {
                $script:AppDataFilhosTemp += $msg.Item
            }

            'appdataConteudoFim' {
                $linha = $script:AppDataPendente
                if ($linha) {
                    Construir-FilhosAppData -Linha $linha -Itens $script:AppDataFilhosTemp
                    $linha.Carregado = $true
                    $linha.Painel.Visibility = 'Visible'
                    $linha.Botao.Content = 'Ocultar conteúdo'
                    $linha.Botao.IsEnabled = $true
                }
                $script:AppDataPendente = $null
                $script:AppDataFilhosTemp = @()
                Finalizar-Trabalho
                Set-Ocupado $false
                $TextoStatusGlobal.Text = 'Conteúdo carregado.'
            }
        }
    }
}

# ----------------------------------------------------------------------------
# Eventos
# ----------------------------------------------------------------------------

$BtnAnalisar.Add_Click({ Iniciar-Analise })

$BtnRecomendados.Add_Click({
    foreach ($nome in $Def.Keys) {
        $script:Linhas[$nome].Check.IsChecked = [bool]$Def[$nome].Padrao
    }
})

$BtnDesmarcar.Add_Click({
    foreach ($nome in $Def.Keys) {
        $script:Linhas[$nome].Check.IsChecked = $false
    }
})

$BtnLimpar.Add_Click({
    $selecionadas = New-Object System.Collections.Generic.List[string]
    foreach ($nome in $Def.Keys) {
        if ($script:Linhas[$nome].Check.IsChecked -eq $true) { $selecionadas.Add($nome) }
    }

    if ($selecionadas.Count -eq 0) {
        [System.Windows.MessageBox]::Show($win, 'Selecione ao menos uma categoria.',
            'Nada selecionado', 'OK', 'Information') | Out-Null
        return
    }

    [int64]$estimativa = 0
    foreach ($nome in $selecionadas) { $estimativa += $script:Linhas[$nome].Bytes }

    $lista = ($selecionadas | ForEach-Object { '  • ' + $Def[$_].Titulo }) -join "`n"
    $extra = ''
    $comAdmin = @($selecionadas | Where-Object { $Def[$_].Admin })
    if ($comAdmin.Count -gt 0 -and -not $script:EhAdmin) {
        $extra = "`n`nAtenção: há itens que exigem administrador e vão falhar sem elevação."
    }

    $texto = "Serão limpos:`n`n$lista`n`nEstimativa: $(Format-Tamanho $estimativa)$extra`n`nContinuar?"
    $resposta = [System.Windows.MessageBox]::Show($win, $texto, 'Confirmar limpeza',
        [System.Windows.MessageBoxButton]::YesNo, [System.Windows.MessageBoxImage]::Question)

    if ($resposta -ne [System.Windows.MessageBoxResult]::Yes) {
        Add-Log 'Limpeza cancelada.' 'Yellow'
        return
    }

    Iniciar-Limpeza -Nomes $selecionadas.ToArray()
})

$BtnAtualizarProgramas.Add_Click({ Iniciar-LeituraProgramas })
$BtnDesinstalar.Add_Click({ Iniciar-Desinstalacao })
$ComboFiltro.Add_SelectionChanged({ if ($script:Programas.Count -gt 0) { Aplicar-FiltroProgramas } })
$ChkComponentes.Add_Click({ if ($script:Programas.Count -gt 0) { Aplicar-FiltroProgramas } })

$BtnProcurarRestos.Add_Click({ Iniciar-BuscaRestos })
$BtnRemoverRestos.Add_Click({ Iniciar-RemocaoRestos })

$BtnProcurarCaches.Add_Click({ Iniciar-BuscaCaches })
$BtnLimparCaches.Add_Click({ Iniciar-LimpezaCaches })
$BtnAnalisarAppData.Add_Click({ Iniciar-AnaliseAppData })

$Abas.Add_SelectionChanged({
    if ($Abas.SelectedIndex -eq 1 -and $script:Programas.Count -eq 0 -and -not $script:Ocupado) {
        Iniciar-LeituraProgramas
    }
})

$BtnAdmin.Add_Click({
    $argumentos = "-NoProfile -ExecutionPolicy Bypass -Sta -File `"$($script:CaminhoPsi)`""
    try {
        Start-Process -FilePath 'powershell.exe' -ArgumentList $argumentos -Verb RunAs | Out-Null
        $win.Close()
    } catch {
        Add-Log 'Elevação cancelada.' 'Yellow'
    }
})

$BtnTema.Add_Click({
    $novo = if ($script:TemaAtual -eq 'Escuro') { 'Claro' } else { 'Escuro' }
    Aplicar-Tema -Nome $novo
})

$win.Add_Closing({
    param($remetente, $evento)
    if ($script:Ocupado) {
        $r = [System.Windows.MessageBox]::Show($win,
            'Uma operação está em andamento. Fechar mesmo assim?',
            'Atenção', [System.Windows.MessageBoxButton]::YesNo,
            [System.Windows.MessageBoxImage]::Warning)
        if ($r -ne [System.Windows.MessageBoxResult]::Yes) {
            $evento.Cancel = $true
            return
        }
        if ($script:PS) { try { $script:PS.Stop() } catch { } }
    }
})

# ----------------------------------------------------------------------------
# Inicialização
# ----------------------------------------------------------------------------

Aplicar-Tema -Nome (Get-TemaSalvo) -Inicial
Construir-Categorias
Update-Disco
$ListaScroll.ScrollToTop()
$win.Add_Loaded({ $ListaScroll.ScrollToTop() })

Add-Log 'Pronto. Use as abas Limpeza, Programas, Restos, Caches e AppData.' 'DarkGray'
Add-Log 'Programas: o uso vem do histórico do Windows e pode faltar em alguns.' 'DarkGray'

if (-not $script:EhAdmin) {
    $BannerAdmin.Visibility = 'Visible'
    $TextoStatusGlobal.Text = 'Dica: reabra como administrador para desinstalar e remover restos sem falhas.'
} else {
    $TextoStatusGlobal.Text = 'Executando como administrador.'
}

$script:Timer = New-Object System.Windows.Threading.DispatcherTimer
$script:Timer.Interval = [TimeSpan]::FromMilliseconds(150)
$script:Timer.Add_Tick({ Processar-Fila })
$script:Timer.Start()

if ($Teste) {
    Write-Host 'Interface carregada com sucesso.'
    Write-Host ("Abas: {0} | Categorias: {1}" -f $Abas.Items.Count, $PainelCategorias.Children.Count)
    $script:Timer.Stop()
    $win.Close()
    exit 0
}

Iniciar-Analise
[void]$win.ShowDialog()
