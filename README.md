# AutWebQR Cookie — Autenticador QR por Celular (v1)

Módulo de autenticação independente: o usuário escaneia um QR Code no PC e aprova a ação pelo celular autorizado. Retorna `exit 0` (aprovado) ou `exit 1` (negado/expirado) para o sistema chamador.

> Esta é a **Versão 1** do projeto. Usa HTTP e token em cookie. Funcional como MVP, mas sem criptografia de transporte nem biometria nativa do aparelho. Evoluiu para [`autwebqr-local`](https://github.com/SEU_USUARIO/autwebqr-local) e [`autwebqr-server`](https://github.com/SEU_USUARIO/autwebqr-server).

## Como surgiu

Desenvolvido para o [SisPonto](https://github.com/SEU_USUARIO/sisponto-qrauth), um sistema de controle de ponto cujo cliente precisava de biometria para autenticar registros. Leitores biométricos físicos com SDK tinham custo inviável — a solução foi usar o smartphone do próprio funcionário como autenticador.

## Como funciona

```
Atalho / sistema externo
  └── chama AutWebQR_Cookie.py --auth
        └── sobe servidor HTTP temporário
        └── exibe QR Code na tela do PC
        └── celular autorizado acessa a URL
        └── usuário aprova ou nega
  └── exit 0 → executa a ação protegida
  └── exit 1 → bloqueia
```

O autenticador não executa nenhuma ação — só aprova ou nega.

## Instalação

Execute PowerShell como Administrador na pasta do projeto:

```powershell
.\instalador_AutWebQR_Cookie.ps1
```

O instalador cria `C:\ProgramData\WinServices\AutWebQR_Cookie\` e configura a porta `8787` no firewall.

## Pareamento do celular

O pareamento é feito pelo **pendrive do gestor** (nunca na máquina do usuário):

```powershell
# No pendrive, como Administrador:
E:\gestor_pendrive\parear_celular_gestor.ps1

# Gerenciar / revogar celulares:
E:\gestor_pendrive\gerenciar_celulares_gestor.ps1
```

## Dependências

```powershell
py -3 -m pip install qrcode[pil]
```

## Integração com outro sistema

```powershell
& python "C:\ProgramData\WinServices\AutWebQR_Cookie\AutWebQR_Cookie.py" `
    --auth --acao "Registrar entrada" `
    --usuario $env:USERNAME --computador $env:COMPUTERNAME `
    --db "C:\ProgramData\WinServices\AutWebQR_Cookie\dados\authqr.db" `
    --timeout 60

if ($LASTEXITCODE -ne 0) { exit 1 }
# continua com a ação protegida...
```

## Banco de dados

| Tabela | Conteúdo |
|---|---|
| `auth_devices` | Celulares autorizados (token hash) |
| `auth_attempts` | Tentativas em andamento |
| `auth_logs` | Histórico completo |

## Limitações desta versão

- Roda em **HTTP** (sem TLS) — vulnerável a interceptação na rede local
- Segredo salvo como **cookie no navegador** do celular — se o usuário limpar os dados do site, precisa parear novamente
- Sem uso de biometria/PIN nativo do smartphone

Estas limitações motivaram a [Versão 2 (autwebqr-local)](https://github.com/SEU_USUARIO/autwebqr-local).

## Estrutura

```
AutWebQR_Cookie.py          # núcleo do autenticador
instalador_AutWebQR_Cookie.ps1
gestor_pendrive/            # scripts do pendrive do gestor
  parear_celular_gestor.ps1
  gerenciar_celulares_gestor.ps1
scripts/
  testar_autenticacao.ps1
desinstalador/
```
