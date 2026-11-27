# Limpar-Windows

![Windows](https://img.shields.io/badge/Windows-10%20%7C%2011-0078D6?logo=windows)
![PowerShell](https://img.shields.io/badge/PowerShell-5.1%2B-5391FE?logo=powershell)
![Licença](https://img.shields.io/badge/licen%C3%A7a-MIT-green)
![Versão](https://img.shields.io/badge/vers%C3%A3o-1.0.0-blue)

Utilitário em PowerShell para Windows 10/11 que reúne limpeza de disco,
desinstalação de programas, caches, restos de programas desinstalados e uma
visão do AppData — com interface gráfica (WPF) e modo terminal.

> Nada é apagado sem confirmação. Restos vão para a Lixeira, caches são
> recriados pelos programas e desinstalações usam o desinstalador oficial de
> cada fornecedor.

<img src="docs/limpeza.png" alt="Aba Limpeza do Limpar-Windows" width="760">

## Recursos

### Limpeza
Arquivos temporários, Lixeira, miniaturas, relatórios de erro, cache do
Windows Update, Delivery Optimization, cache de navegadores, componentes
antigos (WinSxS) e hibernação. Cada categoria explica **o que é** e **o que
acontece se for apagada**, com impacto e exigência de administrador.

### Programas
Lista os programas instalados com tamanho e uma estimativa de último uso,
usando o histórico do Explorer e a contagem do menu Iniciar. Filtros por
tempo sem uso e por "pouco usados". A desinstalação abre o desinstalador
oficial de cada programa, um por vez, e nunca em modo silencioso.

### Restos
Procura pastas em `Program Files`, `ProgramData` e `AppData` que não
correspondem a nenhum programa instalado. Considera programas, apps da
Store, serviços e entradas "App Paths" antes de sugerir algo. O que for
removido vai para a **Lixeira**.

### Caches
Mede caches conhecidos (JetBrains, npm, uv, Bun, Gradle, Steam, NVIDIA,
DirectX, Adobe, CapCut, Postman, Comfy etc.) e caches genéricos de apps
Electron/Chromium. Mostra quais estão em uso e permite limpar por item.
Documentos, projetos, saves e modelos não entram.

### AppData
Mostra as pastas que ocupam mais espaço em `Local`, `Roaming` e `LocalLow`,
com tamanho, última alteração e um rótulo informativo. **Ver conteúdo**
expande os maiores itens internos. Aba somente leitura, para você decidir o
que fazer.

<img src="docs/appdata.png" alt="Aba AppData mostrando pastas e subpastas" width="760">

## Requisitos

- Windows 10 ou 11
- Windows PowerShell 5.1 (já incluído no Windows) — não precisa instalar nada
- Administrador recomendado para Windows Update, WinSxS, hibernação e
  alguns desinstaladores

Não há dependências externas, telemetria ou acesso à internet. O script lê
apenas arquivos e chaves do próprio computador.

## Como usar

### Interface gráfica

Baixe o repositório (ou use `git clone`) e dê **duplo clique** em:

```
Limpar-Windows.cmd
```

O atalho abre a interface sem depender da política de execução do PowerShell
e sem deixar uma janela de console aberta.

### Terminal

```powershell
# Abre o terminal pelo atalho
Limpar-Windows.cmd cli

# Ou chamando o PowerShell diretamente
powershell -NoProfile -ExecutionPolicy Bypass -File .\Limpar-Windows.ps1
```

Sem `-Executar`, o script apenas analisa e relata. Para limpar:

```powershell
.\Limpar-Windows.ps1 -Executar
.\Limpar-Windows.ps1 -Executar -Pesados
```

### Parâmetros do terminal

| Parâmetro | O que faz |
|---|---|
| `-Executar` | aplica a limpeza (sem ele, só analisa) |
| `-Categorias Temp,Lixeira` | limita a limpeza a categorias específicas |
| `-Pesados` | inclui WinSxS (DISM) e hibernação |
| `-DiasMinimos 1` | idade mínima dos temporários, em dias |
| `-DiasRestos 7` | idade mínima para uma pasta ser considerada resto |
| `-Sim` | não pede confirmação |
| `-Rapido` | pula a varredura das pastas pessoais |
| `-Explicar` | explica cada categoria e o impacto de apagar |
| `-Programas` | relatório de programas e último uso estimado |
| `-Restos` | relatório de pastas órfãs |
| `-Caches` | relatório de caches de programas |
| `-AppData` | relatório das maiores pastas do AppData |
| `-ListarApps` | gera `programas-instalados.csv` |

Os modos `-Programas`, `-Restos`, `-Caches` e `-AppData` são **somente
leitura**; a remoção fica na interface visual, com confirmação.

### Exemplos

```powershell
# Só medir
.\Limpar-Windows.ps1

# Entender o impacto de cada categoria
.\Limpar-Windows.ps1 -Explicar

# Limpar temp e Lixeira sem perguntar
.\Limpar-Windows.ps1 -Executar -Categorias Temp,Lixeira -Sim

# Ver onde o AppData está gastando
.\Limpar-Windows.ps1 -AppData
```

## Segurança

- Toda ação destrutiva pede confirmação e mostra a lista e o total.
- Restos e itens de AppData revisados vão para a **Lixeira** (reversível).
- Caches conhecidos são apagados em definitivo porque é isso que libera
  espaço; os programas os recriam.
- Desinstalação nunca usa flags silenciosas: abre o desinstalador do
  fabricante para você concluir ou cancelar.
- Não remove documentos, projetos, saves ou modelos.
- Não envia dados para lugar nenhum.

Apesar dos cuidados, use por sua conta e risco. Faça backup de dados
importantes e revise o que está marcado antes de confirmar.

## Estrutura do projeto

```
Limpar-Windows.cmd        atalho que abre a GUI (ou o terminal com "cli")
Limpar-Windows-GUI.ps1    interface WPF com as cinco abas
Limpar-Windows.Core.ps1   motor compartilhado (medição, limpeza, classificações)
Limpar-Windows.ps1        versão de terminal
docs/                     imagens usadas no README
.github/workflows/        validação de sintaxe no GitHub Actions
```

O núcleo é compartilhado: GUI e terminal executam exatamente a mesma lógica.

## Limitações

- **"Sem dados de uso" não significa "não usado".** O Windows não mantém
  telemetria confiável por programa; quem é aberto por terminal, launcher ou
  script pode não aparecer.
- Apps da Microsoft Store são reconhecidos, mas não aparecem na lista de
  desinstalação.
- A lista de caches é curada; apps fora dela não aparecem na aba Caches.
- A detecção de restos é uma triagem por nome, serviços e locais de
  instalação — sempre revise antes de remover.
- Interface em português e suporte apenas a Windows.

## Desenvolvimento

Valide a sintaxe dos scripts:

```powershell
Get-ChildItem *.ps1 | ForEach-Object {
    $erros = $null
    [void][System.Management.Automation.Language.Parser]::ParseFile(
        $_.FullName, [ref]$null, [ref]$erros)
    if ($erros) { $erros | ForEach-Object { $_.Message } } else { "OK: $($_.Name)" }
}
```

O workflow em `.github/workflows/validate.yml` faz essa checagem em cada
push e pull request.

## Licença

Distribuído sob a licença MIT. Veja [LICENSE](LICENSE).
