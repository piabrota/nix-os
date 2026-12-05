# Hermes Agent na piabrota

[English](HERMES.md)

O [Hermes Agent](https://github.com/NousResearch/hermes-agent) é o agente da Nous Research: um
programa em Python que conversa por plataformas de chat (Telegram, Discord, Slack e outras), usa
ferramentas e roda tarefas agendadas. Esta máquina o roda como a unit `hermes-agent` (`hermes.nix`):
o gateway de mensagens dele, que responde nas plataformas cujos tokens tem.

O projeto publica um flake com um pacote e um módulo NixOS (`nixosModules.default`). O `flake.nix`
daqui o traz como o input `hermes-agent`, e o `hermes.nix` só escolhe as opções. Para o projeto, Nix
e NixOS são plataforma de nível 2: o flake e o módulo são mantidos "no melhor esforço", e um commit
na `main` deles pode quebrá-los. Por isso o `flake.nix` fixa o input numa tag de release, e o
`flake.lock` guarda o commit dessa tag. A atualização semanal do flake (`flake-update.yml`) não
consegue tirá-lo da release.

O que existe para o Hermes, e o que esta máquina usa: [`AWESOME-HERMES.ptBR.md`](AWESOME-HERMES.ptBR.md).

## O que o `hermes.nix` escolhe

| | |
|---|---|
| Modo | Nativo: um serviço systemd no host, com o sandbox do módulo (`ProtectSystem=strict`, `NoNewPrivileges`, `PrivateTmp`). Não o modo container, que pediria Docker ou Podman. |
| Host | piabrota2 (KVM 4), a segunda VPS, desde a mudança do piabrota (KVM 1) no [MIGRATION-KVM4.md](MIGRATION-KVM4.md). O `hermes.nix` define o que não depende da máquina e deixa o resto nos padrões do upstream: o pacote `full`, 10 subagentes de cada vez, 128 agentes em cache, sem limite de jobs de cron em paralelo, 4 kernels, mídia de 128 MiB. O `hosts/piabrota2` limita o gateway a `MemoryMax=8G` e `CPUWeight=50`. |
| Pacote | O padrão do flake, `full`, uns 700 MB a mais (voz, Bedrock, Modal e afins). Ele soma os extras `messaging` (Telegram, Discord, Slack), `mcp` e `ddgs`. |
| Modelo | `qwen3.8-flash` com raciocínio médio, pelo provedor `qwen-flash`, usa a API Chat Completions compatível com OpenAI da assinatura Qwen. Entre no Qwen Code como o usuário do Hermes. |
| Segredos | `/var/lib/hermes-secrets/hermes.env`, escrito à mão na máquina, só root lê. Nunca no repositório nem na store. |
| Limites | `MemoryMax=8G` (metade de 16 GB) e `CPUWeight=50` (metade da fatia das outras unidades) no gateway, para o sshd e um deploy terem espaço. A unidade do painel tem `MemoryMax=2G` ("O painel web"). |
| Estado | `/var/lib/hermes` (`HERMES_HOME` é `/var/lib/hermes/.hermes`): a configuração, a memória, as sessões e o `.env`. |
| CLI | `hermes` no PATH (`addToSystemPackages`), sobre o mesmo estado do serviço; o `h0ffmann` o roda com `sudo -u hermes hermes ...` e não está no grupo `hermes` (a aba Chat do painel exige um grupo privado). |

A configuração fica no Nix: no NixOS, `hermes setup`, `hermes config set` e
`hermes gateway install` recusam mudar o que o módulo gerencia. Mude o `hermes.nix` num PR.

## Interfaces

Como as pessoas e as tarefas chegam ao Hermes, e onde cada parte é definida. A regra vale para
todas: a escolha fica no `hermes.nix`, e o token ou a lista de usuários permitidos fica no arquivo
de segredos na máquina (nunca aqui, e nunca um valor num PR).

| Interface | Como roda aqui | No `hermes.nix` | Na máquina (`hermes.env`) |
|---|---|---|---|
| Telegram | Modo polling, sem porta aberta. Responde só aos usuários permitidos. Reações (👀, ✅) trocam as mensagens de "ainda trabalhando". | `settings.telegram.reactions`; `HERMES_TELEGRAM_DISABLE_FALLBACK_IPS` (sem consultas DNS-over-HTTPS do Telegram por terceiros); mídia lida na RAM limitada a 20 MiB (`gateway.max_inbound_media_bytes`) | `TELEGRAM_BOT_TOKEN`, `TELEGRAM_ALLOWED_USERS` |
| Discord | Um bot no servidor do dono, que responde só ao usuário permitido. Sem voz: o pacote `full` não está instalado, então o aviso de Opus no log é esperado. | `DISCORD_MAX_ATTACHMENT_BYTES` em 20 MiB, o mesmo limite do Telegram | `DISCORD_BOT_TOKEN`, `DISCORD_ALLOWED_USERS` |
| Slack | Está no extra `messaging`; aqui só ficam os nomes das variáveis (veja "Configurar uma vez na máquina"). | nada | `SLACK_BOT_TOKEN`, `SLACK_APP_TOKEN`, `SLACK_ALLOWED_USERS` |
| Cron | O agendador do próprio Hermes, dentro do gateway: uma tarefa por vez, resultado no canal principal (`/sethome`, veja "Discord"), sem cabeçalho e rodapé. Datas em `America/Sao_Paulo`. | `settings.cron.max_parallel_jobs = 1`, `settings.cron.wrap_response = false`, `settings.timezone` | nada |
| Exportação das skills | O job do cron `no_agent` `skills-export`, todo dia às 01:45 `America/Sao_Paulo`, roda `~/.hermes/scripts/export-skills.sh`, que roda o `piabrota export-skills` (`scala/hermes/ExportSkills.scala`). Ele copia as skills que o Hermes criou, e as skills do nix-os que ele carrega, para um pull request no piabrota/skills. O cron dá a ele o `PATH` da unidade; o comando tem `git`, `gh` e o coreutils no seu próprio PATH, acrescenta `/run/current-system/sw/bin` (para o `nix` e o `hermes`) e para com `skills export failed: <tool> is not on the PATH` quando falta uma ferramenta. A mensagem vai para o canal principal do Discord. | `hermesHomeFiles."scripts/export-skills.sh"` | nada |
| Atualização da grade | O job do cron `no_agent` `grid-refresh`, todo dia às 02:30 `America/Sao_Paulo`, roda `~/.hermes/scripts/refresh-grid.sh`, que roda o `piabrota refresh-grid` (`scala/hermes/RefreshGrid.scala`). Ele atualiza os dados da grade ▲ do piabrota/room (`public/grid/`) em um pull request. Ele roda o `just grid` da room no shell de desenvolvimento Node dela, em um clone próprio, `/var/lib/hermes/workspace/room-src`, e depois o `scripts/check.mjs` da room. Ele não abre um segundo PR enquanto houver um PR aberto com um branch `hermes/grid-refresh*`, e não imprime nada quando nada muda. Ele não usa modelo. A primeira execução baixa o shell de desenvolvimento Node da room e os pacotes npm do lockfile dela (uns 100 MB, depois em cache em `room-src/node_modules`). As execuções seguintes buscam cerca de 1.300 pontos de vento no Open-Meteo (grátis, CC BY 4.0, 600 pontos por minuto) e um chunk do Copernicus Marine, e levam alguns minutos de um núcleo. O site da room só mostra os dados depois do próximo bump do pin da room no nix-os. A mensagem vai para o canal principal do Discord. | `hermesHomeFiles."scripts/refresh-grid.sh"` | nada |
| CLI | `hermes` no PATH, sobre o estado do próprio serviço; o `h0ffmann` o roda com `sudo -u hermes hermes ...`. Ele não está no grupo `hermes`: o upstream recusa o socket de controle do gateway quando esse grupo tem outro membro, e a aba Chat do painel não consegue conectar. | `addToSystemPackages` | nada |
| Servidores MCP | DeepWiki e Context7, remotos, sem chave; nada roda na máquina por eles. | `mcpServers`; `settings.mcp.auto_reload_on_config_change = false` | nada |
| Painel web | O `hermes dashboard` do upstream, a unidade `hermes-backend`, só em 127.0.0.1:9119; o nginx o serve em `https://hermes.piabrota.art` com TLS e basic auth (`hermes-web.nix`, veja "O painel web"). | nada: `piabrota.hermesWeb` no `hermes-web.nix` | nada: o arquivo do basic auth é `/var/lib/hermes-web-secrets/htpasswd` |

Sem a lista de usuários permitidos de uma plataforma, o gateway recusa todos nela. Sem o arquivo
de segredos, ele sobe sem plataforma e roda só as tarefas agendadas.

Se uma sessão ficar grande demais, envie `/new` no Discord para iniciar uma conversa sem o histórico anterior.

O Hermes usa o login Qwen Plus feito no Qwen Code com o usuário do serviço. O comando local renova o login quando necessário, com a mesma trava do Qwen Code.

## Ajustes de execução

O que o `hermes.nix` define além do modelo e dos complementos, para 1 vCPU, 1 GB e a cota de uma
assinatura. A pesquisa de cada chave no commit fixado está em
[`AWESOME-HERMES.ptBR.md`](AWESOME-HERMES.ptBR.md).

| Ajuste | Valor | Por quê |
|---|---|---|
| `fallback_providers` (principal e `delegation`) | GPT-6 Luna pelo Codex, depois Muse Spark 1.3 Contributor pelo OpenCode Go | Entre no Codex como usuário `hermes` com `hermes auth add openai-codex --type oauth`. O Hermes inclui esse provedor e dispensa o binário do Codex. |
| `model.default` | `qwen3.8-flash` (`qwen-flash`) | Raciocínio médio nas conversas. |
| `model.context_length` | 1.000.000 | O endpoint compatível com OpenAI do Qwen não fornece metadados do modelo ao Hermes; fixe a janela documentada de um milhão de tokens para que a compactação use o limite real. |
| `delegation.model`, `auxiliary.goal_judge` | `qwen3.8-flash` (`qwen-flash`) | Use o Qwen Flash para delegação de leitura e para o juiz de objetivos. O Hermes deriva os títulos de sessão sem chamar o modelo. |
| `delegation` | até 2 filhos, 50 iterações cada, um nível | Pouca ramificação, para uma vCPU e a cota. |
| `agent.max_turns`, `tool_loop_guardrails.hard_stop_enabled` | 60, ligado | Um limite por execução e uma parada firme em laços de ferramentas. |
| `agent.api_max_retries`, `fallback.min_switch_reset_seconds` | 1, 30 s | Permite uma nova tentativa. O Hermes pode continuar no Qwen Flash quando o provedor informa que a cota volta em menos de 30 segundos. |
| `goals.max_turns` | 6 (padrão 20) | O `/goal` é o loop Ralph do Hermes: ele continua uma tarefa sozinho até o juiz dizer que acabou. Cada turno pode usar até 60 chamadas ao modelo, então 6 turnos mantêm um objetivo dentro da cota; o `/goal resume` dá mais 6. |
| `compression.threshold`, `compression.threshold_tokens`, `compression.protect_last_n` | 0,70, 700.000, 20 | Compacta aos 70% da janela fixada, limitado a 700.000 tokens. O limite anterior de 16.000 tokens ficava abaixo do prompt registrado, de 44.000 tokens, e causava tentativas repetidas sem redução útil. Mantém as últimas 20 mensagens. |
| `auxiliary.compression` | Qwen Flash com raciocínio baixo; Codex Luna e depois OpenCode Go como alternativas | Um token Qwen expirado não bloqueia os resumos; a tarefa separada de compactação usa a mesma ordem de alternativas das conversas. |
| `compression.proactive_prune_tokens` | 48.000 | Só reduz resultados antigos de ferramentas quando há histórico suficiente para recuperar, evitando tentativas repetidas sem efeito. |
| `tool_output` | 12.000 / 300 / 500 | Limita a saída do terminal a 12.000 bytes e a leitura de arquivos a 300 linhas por página, com 500 caracteres por linha. Assim, as próximas chamadas levam menos saídas de ferramentas. |
| `prompt_caching.cache_ttl` | `auto` | 1 h no chat (as pessoas pausam), 5 min no cron e nos subagentes. |
| `mcp.auto_reload_on_config_change` | desligado | Mudar a configuração não recarrega os servidores MCP (o que derrubaria o cache do prompt); só um deploy muda a configuração. |
| `agent.agent_cache.max_size` | 16 | Menos agentes em cache, para poupar RAM. |
| `code_execution.max_session_kernels` | 1 | Um kernel de código por vez. |
| `sessions` | apaga com mais de 45 dias e depois faz vacuum no `state.db` | Disco. |
| `security.allow_lazy_installs` | desligado | O Nix cuida das dependências: sem `pip install` em tempo de execução. |
| `model_catalog.enabled`, `updates.check`, `telemetry.shared_metrics.enabled` | desligados | Sem catálogo de modelos baixado da Nous, sem checagem de atualização (o Nix cuida delas) e nada enviado à Nous. |

O Hermes não reinicia sozinho quando um deploy muda os arquivos dele: a ativação reescreve
`config.yaml`, `.env`, `SOUL.md`, `AGENTS.md` e os links dos plugins, mas a unit não muda. Por
isso o `hermes.nix` os lista como `reloadTriggers` do `hermes-agent` (as configurações, o
ambiente, os servidores MCP, as skills opcionais, os plugins e os dois documentos). Quando você
adicionar um novo tipo de entrada ao módulo, adicione-o ali também. Sem isso, um deploy deixa o
processo antigo rodando com a configuração antiga.

O reload é um reinício gracioso. O `ExecReload` manda um `SIGUSR1`; o gateway não aceita trabalho
novo, deixa terminar os turnos, os jobs de cron e os subagentes em andamento (no máximo
`agent.restart_after_turn_timeout`, 600 s aqui) e sai com o código 75. Então a configuração nova
começa. Antes disso, um deploy parava a unit com `SIGTERM` e cortava o turno em andamento,
inclusive quando o merge era um PR do próprio Hermes. Um pacote novo do Hermes muda o `ExecStart`
da unit, e isso ainda a reinicia na hora. Enquanto ele drena, uma mensagem nova espera o gateway
voltar.

O processo principal da unit é o `piabrota gateway-wrapper` (`scala/hermes/GatewayWrapper.scala`),
não o gateway. Ele repassa
`SIGUSR1` e `SIGTERM` ao gateway. O gateway roda com `--external-supervisor`. Isso avisa que o
systemd é o dono dele, então um reload sai com o código 75 e não inicia um gateway separado.

No código 75 o wrapper inicia o gateway de novo, ele mesmo, na hora, sem pausa. A unit continua
ativa, e o `RestartSec` não faz parte do reload. Antes, o systemd esperava 5 s (`Restart=always`).
Nesse intervalo a aba Chat do painel (`hermes-backend`) não achava gateway e iniciava um segundo.
Esse gateway fica fora do `hermes-agent`. O gateway novo da unit dizia "already serves" e saía na
hora, e o systemd o reiniciava a cada 6 s (2026-11-05). Se o gateway sai com 75 mais de 5 vezes em
60 s, o wrapper sai com 1, e o systemd reinicia a unit e a conta.

Quando outro gateway serve o host, o gateway novo sai na hora com o código 75 (versões antigas
podem usar 0). Um reload também sai com 75, então o wrapper usa o tempo de execução para separar os
dois. O reload vem depois de uma execução longa, porque o gateway drena o trabalho antes. Um
gateway de fora faz o novo sair em até 20 s. Se isso acontece e o `gateway.pid` nomeia outro
processo vivo, o wrapper não sai e não conta um reload. Ele registra `another gateway (pid N) serves
this host (the gateway exited S): waiting for it to exit` e olha a cada 5 s. Quando esse processo
termina, o wrapper inicia o próprio gateway. O `SIGTERM` encerra a espera na hora. O teste é o
`scala/hermes/GatewayWrapper.test.scala`.

## Quem ele é

O `hermes/SOUL.md` é a identidade dele: piabrota-hermes, nesta VPS, no DeepSeek V4.1 Flash. O arquivo diz o
que ele tem e o que não tem, e traz regras tiradas do dogma do piabrota (`piabrota/mu`, `DOGMA.md`):
ele nunca lê nem repete um segredo, nunca dá push nem faz merge, só aceita alertas de fontes
oficiais e cita o que afirma. Ele tem uma regra fixa do dono: toda mensagem com notícia boa (uma melhoria, um conserto que
deu certo, uma checagem que voltou ao normal) começa com **piou a melhoria**. O arquivo também explica que a linha "Claude Code" no começo do prompt
é o jeito de a assinatura se autenticar. O `hermes/AGENTS.md`, no diretório de trabalho dele, é o
resumo: o dono, os repositórios do piabrota e do marola, as fontes oficiais para os watchers, os jobs
que o dono pode pedir e esta VPS. A ativação instala os dois a cada deploy: mude-os aqui, num PR. O
fuso horário é `America/Sao_Paulo`, e o usuário `hermes` lê o journal (`systemd-journal`) para a
checagem diária da máquina.

## Complementos

Todos ficam declarados no `hermes.nix`, então chegam com um deploy e andam junto com o input do flake.

| Complemento | Tipo | Para quê |
|---|---|---|
| `mcp`, `ddgs` | extras | O cliente MCP (sem ele os servidores abaixo não fazem nada) e a busca do DuckDuckGo, sem chave. Desde a v0.23.0 o `ddgs` é um provedor de busca na web, não uma skill: o Hermes o escolhe quando não há outra chave de web. |
| DeepWiki, Context7 | servidores MCP remotos, sem chave | Perguntas sobre repositórios públicos (piabrota, marola-dev, nixpkgs) e documentação atual de bibliotecas. Nada roda na máquina por causa deles. |
| `watchers`, `rss-feeds` | skills opcionais | Consultam RSS, APIs JSON e o GitHub sem repetir aviso, no cron do Hermes: boletins de balneabilidade, alertas da Defesa Civil e do INMET, notícias do mar |
| `research-paper-writing` | skill opcional | Artigos científicos, junto com as skills `arxiv` e `grounded-citations`, que já vêm no pacote |
| `ast-grep` | skill opcional, mais o `pkgs.ast-grep` | Busca estrutural em código |
| `manim` | pacote (`pkgs.manim`, 0.20.1, MIT) | Renderiza animações de matemática e explicativas em vídeo, para a skill `hermes-manim`. Vem do nixpkgs porque a instalação da página do Manim (`uv`) está na lista de bloqueio: `uv tool install`, `uv add`, `uv pip install` e `pip install` são bloqueados, e as ferramentas vêm fixadas pelo Nix. Só CPU; soma cerca de 2,4 GiB ao closure da piabrota2, o único host que tem o Hermes. O build do nixpkgs falha em dois testes neste pin, `test_ImageMobject` e `test_ImageInterpolation`: o Pillow do pin recusa `Image.fromarray(..., mode="RGBA")` num array float em `Camera.display_image_mobject`. O `hermes.nix` os desliga (`disabledTests`); por isso a própria máquina compila o Manim, já que o Hydra não tem build em cache. O custo é real: uma cena com `ImageMobject` falha. Texto, `MathTex` e formas funcionam. Remova o override quando o nixpkgs corrigir o build. |
| `gh` | pacote | Para a skill `github`, que já vem no pacote. Ponha um token fine-grained só com acesso de leitura no arquivo de ambiente como `GITHUB_TOKEN`: ela lê, e não consegue dar push nem fazer merge. |

As skills opcionais formam um diretório só de leitura em `skills.external_dirs`, tirado do
`optional-skills/` do projeto no commit fixado. As skills que vêm no pacote (`arxiv`, `github`,
`obsidian`, `weekly-review-planning` e as outras) já estão lá. Ficaram de fora, porque pedem Node,
Go ou Homebrew na máquina: `pr-lens`, `qmd`, `llm-wiki`, `blogwatcher`, `archify`. Ficaram de fora
pelo tamanho da máquina: voz, as skills de `mlops`, um navegador local e o `computer-use`.

As skills do próprio dono ([h0ffmann/skills](https://github.com/h0ffmann/skills)) formam um
segundo diretório só de leitura em `skills.external_dirs`, fixado por commit. Cada uma vira um
comando no chat: veja [`HERMES-SKILLS.md`](HERMES-SKILLS.md) (em inglês) para a lista, o que ficou
de fora e por quê, e por que não é um submódulo do git.

## Complementos da comunidade

Escolhidos da [awesome-hermes-agent](https://github.com/0xNyk/awesome-hermes-agent) e do catálogo de
plugins da Nous (`plugin-catalog/` no commit fixado do hermes-agent) em 2026-11-03. Cada um foi lido antes de ser fixado (licença, último commit, cada ponto de entrada, e o que ele roda,
lê e envia), e está fixado por commit no `hermes.nix`:

| Complemento | Tipo | Para quê |
|---|---|---|
| [custom-dangerous-patterns](https://github.com/scross01/hermes-custom-dangerous-patterns-plugin) v0.5.2 (MIT) | plugin | Bloqueia comandos de terminal que batem com o `hermes/dangerous-patterns.yaml`: escrita no GitHub (`git push`, `gh pr merge`, `gh api -X POST` e os outros), leitura de segredos, `sudo` e rebuilds, e instalações ou `curl \| sh`. A lista fica na store, então o agente não consegue editá-la. |
| [evidence-ledger-research](https://github.com/markoblogo/abvx-agent-skills) (MIT) | skill | Disciplina de fonte, data, unidade e célula de tabela quando ele tira números de boletins, PDFs e artigos. |
| [tripwire](https://github.com/percyhendrux123-prog/hermes-tripwire) v0.1.1 (MIT) | plugin | Grava uma linha JSON para cada ação recusada (uma ferramenta bloqueada pela lista de bloqueio ou por outro hook, ou uma aprovação negada, cancelada ou expirada) em `/var/lib/hermes/.hermes/tripwire/events.jsonl`. Ele não guarda argumentos, resultados nem texto de mensagem, e não acessa a rede. Um arquivo `~/.hermes/tripwire/TEST_BLOCK` com `default <ferramenta>` bloqueia essa ferramenta, para testar um alerta; apague o arquivo para parar. |
| [inbox](https://github.com/NousResearch/hermes-labs-plugins/tree/main/inbox) (MIT, Nous Research Labs) | plugin | `hermes inbox` (e `--json`): uma lista só de leitura dos jobs do cron que falharam ou estão pausados, dos subagentes parados, dos processos órfãos, do trabalho em andamento e das próximas execuções do cron. Só um comando de CLI: nenhuma ferramenta e nenhum hook no chat. |
| [telegram-business](https://github.com/NousResearch/hermes-labs-plugins/tree/main/telegram-business) (MIT, Nous Research Labs) | plugin | Escreve rascunhos de resposta aos clientes de uma conta Telegram Business e só envia quando o dono toca em Send; `/biz` no Telegram. Não faz nada até uma conta Business (Telegram Premium) conectar o bot. Os rascunhos vão para o modelo principal. |
| [workflow-record](https://github.com/NousResearch/hermes-labs-plugins/tree/main/workflow-record) (MIT, Nous Research Labs) | plugin | `hermes record` grava um fluxo no navegador por CDP, e a skill dele deixa o `/learn` transformar a gravação em skill. Aqui não faz nada: a máquina não roda navegador. |
| [github-copilot](https://github.com/NousResearch/hermes-labs-plugins/tree/main/github-copilot) (MIT, Nous Research Labs) | plugin | O GitHub Copilot como provedor de modelo. Aqui não faz nada: esta configuração não o seleciona, e ele só chama o GitHub num perfil que escolheu o Copilot. |
| [error-ledger, aux-ledger, approval-ledger, stop-ledger](https://github.com/olric3015/hermes-plugins) (MIT) | plugins | Registros locais, lidos no chat: `/errors` (chamadas de modelo que falharam, por causa), `/aux` (tokens das tarefas laterais do flash), `/approval-log` (quantas vezes cada regra da lista de bloqueio perguntou, e as respostas), `/stop-log` (turnos parados com `/stop` ou `/new`). Só metadados, nenhum texto de prompt, sem rede; cada arquivo é aparado depois de 2 MB. |
| [progress-squash](https://github.com/pierrenode/hermes-progress-squash) (MIT) | plugin | Reduz a uma linha os redesenhos de uma barra de progresso na saída do terminal antes de o modelo lê-la. Sem rede, sem arquivos. |
| [public-holidays](https://github.com/Akloenx123/hermes-public-holidays) (MIT) | plugin | Feriados e contas de dias úteis (inclusive do Brasil e dos estados), calculados em código, para os resumos do cron e os prazos. GET em `date.nager.at` com um código de país e um ano, sem chave. |
| [gh-ref, wiki-ref](https://github.com/EloquentBrush0x/hermes-context-refs) (MIT) | plugins | `@gh:dono/repo#N` anexa uma issue ou um pull request público (GET anônimo em `api.github.com`); `@wiki:<título>` anexa uma seção da Wikipédia. Sem token, sem arquivos. |
| [memory-rewind](https://github.com/AhmetArif0/hermes-memory-rewind) v1.3.2 (MIT) | plugin | Um histórico de versões de `memories/MEMORY.md`, `memories/USER.md`, `SOUL.md` e `skills/`, num repositório git bare em `plugin-data/memory-rewind/`, gravado por uma thread em segundo plano depois de cada mudança. `/memory-history` no chat (só leitura); `sudo -u hermes hermes memory-rewind restore <versão> memory` na máquina devolve um arquivo e imprime o comando que desfaz a restauração. Só `git` local, sem rede; nunca lê `.env`, `auth.json` nem os bancos. O uso de disco cresce a cada mudança; ainda não foi medido no piabrota2. O `SOUL.md` vem da store a cada ativação, então restaurá-lo vale só até o próximo deploy. |
| [hermes-guide](https://github.com/iap/hermes-guide) v0.8.12 (MIT) | plugin | `/hermes-doctor` no chat e `hermes guide` na máquina: dez checagens só de leitura (config, MCP, skills, comandos, hooks, plugins, memórias, sessões, armazenamento, atualização). O relatório cita trechos curtos da memória e os ids e contagens de tokens de sessões descontroladas. Cada execução faz um `git ls-remote` do próprio repositório para avisar de versão nova (nenhum com `--fast`); o `proactive` (as checagens no início e no fim de cada sessão) fica desligado. As 22 skills de diagnóstico dele são um tap à parte e não estão instaladas. |
| [hermes-plugin-guard](https://github.com/mauricemohr88-debug/hermes-plugin-guard) v0.2.1 (MIT) | plugin | `hermes plugin-guard scan <diretório> --fail-on high`: uma varredura estática de um plugin candidato (manifesto, Python, dependências, segredos) que nunca importa nem roda o código. Uma ferramenta só de leitura, `plugin_guard_review_candidate`, para um plugin instalado e não habilitado; aqui todo plugin vem do Nix e está habilitado, então o caminho é a CLI. Sem rede. Só o `src/` é instalado, sem as fixtures de teste inseguras do scanner. É o portão de todo plugin proposto depois dele (`hermes/AGENTS.md`, "Plugins"). |
| [kvm4-health](../hermes/skills/kvm4-health/SKILL.md) (este repositório) | skill | `kvm4-health`: memória, swap, pressão, carga, disco e o journal, e para `hermes-agent`, `hermes-backend`, `pgx`, `openrig` e a slice do usuário `hermes` (onde rodam os jobs do cron) a memória agora e o `MemoryPeak` contra o `MemoryMax`, tarefas e reinícios; o crescimento do `/` por dia e o do `hermes-agent` sem reinício, a partir de uma amostra a cada 30 minutos. Os limites de `WARN` e `CRIT` são variáveis `KH_*`. O vigia é um job do cron `no_agent` sobre `~/.hermes/scripts/kvm4-health-alert.sh`: nenhuma chamada ao modelo, e uma mensagem só quando os achados mudam (de novo a cada 6 horas, e uma vez na recuperação). O Hermes cria o job uma vez, a partir da skill. Só leitura no sistema; ele grava apenas em `plugin-data/kvm4-health/`. `just remote-health` roda o script do seu computador. |
| [rbi](../hermes/skills/rbi/SKILL.md) (este repositório) | skill | `/rbi <prompt>`, "refine before implementing" (refinar antes de implementar). Corrige ortografia e gramática, põe uma ideia em cada linha, rotula objetivo, restrições, entrega e uma checagem `Done when`, e lê o que o prompt cita antes de perguntar. Quando falta algo que muda o resultado, repete o pedido com as palavras dele, faz uma pergunta de cada vez, apresenta duas ou três abordagens com a sua escolha e pede um sim a um desenho curto antes de construir um projeto. Depois planeja os passos para o tempo de execução (o que roda em paralelo; quem faz cada passo: o agente, subagentes, omp ou o dono) e faz o trabalho. Flags no prompt: `--dry` para depois do plano, `--go` dispensa as perguntas, `--pt` liga o ponytail, que fica desligado sem ela: a tarefa do omp recebe regras enxutas, depois uma revisão do omp só de leitura com a skill `ponytail-review`, e uma rodada de correção só para achados Must fix confirmados. Os passos de conversa seguem a skill `brainstorming` de [obra/superpowers](https://github.com/obra/superpowers) (MIT), que também está instalada como plugin (linha abaixo): o `/rbi` é o caminho explícito, e o plugin é o automático. Sem rede, sem script, sem permissão nova. Um merge reinicia o `hermes-agent`, porque o diretório de skills faz parte da configuração dele. |
| [hermes-manim](../hermes/skills/hermes-manim/SKILL.md) (este repositório) | skill | Como renderizar uma animação do [Manim](https://www.manim.community) nesta máquina: o comando `manim` no PATH, uma pasta para cada trabalho no workspace, `-ql` para um rascunho e `-qm` para o vídeo que vai ao dono, os limites de CPU, memória e disco, e o `manim-smoke` (`scala/hermes/ManimSmoke.scala`), que renderiza a cena de teste da skill, `scripts/smoke.py` (um título, uma equação, um círculo) e imprime `ok`. É a parceira da skill `manim-video`, que diz como fazer uma boa animação. Nada roda até o Hermes iniciar uma renderização. |
| [superpowers](https://github.com/obra/superpowers) v7.0.2 (MIT) | plugin | Plugin da comunidade (fora do catálogo da Nous), lido na v7.0.2 e fixado por commit. Traz 15 skills: `brainstorming`, `writing-plans`, `subagent-driven-development`, `systematic-debugging`, `test-driven-development` e outras. O hook `pre_llm_call` dele põe um texto de bootstrap (cerca de 5 KB) no primeiro turno de cada sessão que não seja de subagente, inclusive as de cron. O texto manda o modelo procurar uma skill adequada antes de agir. A skill `brainstorming` faz uma pergunta de cada vez e quer um desenho aprovado antes de qualquer construção. O código do plugin não faz chamada de rede. O companheiro visual do `brainstorming` precisa de node, que esta máquina não tem, e por isso fica inerte. A varredura com `hermes plugin-guard` deu um achado baixo (sem SECURITY.md). |
| [hermes-cron](https://github.com/itpartypattaya/hermes-cron) v1.5.2 (MIT) | skill | Regras para os jobs do cron: pausar, desativar ou remover; e `no_agent`, a checagem prévia `wakeAgent` e `[SILENT]`, para que um tick sem novidade não chame o modelo. O script de diagnóstico dela, só de leitura, pede `python3`, que não está no `PATH` do Hermes aqui; as regras funcionam sem ele. |
| [synalinks](https://github.com/SynaLinks/synalinks-skills) (Apache-2.0), commit `092970a` | skill | Uma skill, `synalinks` (categoria `software-development`): como escrever código para o framework Synalinks, um framework neuro-simbólico de LMs em Python, no formato do Keras. Tem um `SKILL.md` de 19 KB, documentos de referência com logs de execução, e 18 scripts de exemplo. O Hermes os lê e não executa nenhum: esta máquina não tem Python para o Hermes nem o pacote `synalinks`. A descrição é longa (cerca de 1,2 KB) e aparece na lista de skills de toda sessão. Ela carrega quando uma tarefa cita o Synalinks. Lida nesse commit e fixada por hash; um commit novo é um PR. |

### Duas formas de enviar um prompt confuso

Um prompt com erros de digitação, ideias coladas ou sem o motivo pode seguir por dois caminhos. Os dois estão ligados.

| | `/rbi <prompt>` | superpowers (automático) |
|---|---|---|
| Como começa | Você digita o comando. | O texto de bootstrap carrega no primeiro turno de cada sessão. O modelo decide sozinho usar uma skill. |
| O que faz | Corrige ortografia e gramática, põe uma ideia em cada linha, planeja os passos para o tempo de execução e diz quem faz cada passo: o Hermes, subagentes, omp ou você. | O `brainstorming` faz uma pergunta de cada vez e escreve um desenho. O `writing-plans` escreve os passos. Outras skills cobrem testes, depuração e revisão. |
| Perguntas | Uma mensagem, no máximo uma vez por tarefa. Uma mudança pequena segue direto. | Uma pergunta de cada vez, e um projeto espera o desenho aprovado. |
| Flags | `--dry` para depois do plano. `--go` dispensa as perguntas. `--pt` liga o ponytail. | Nenhuma. Diga em palavras que não quer perguntas. |
| Custo | Sem hook e sem texto extra. | Cerca de 5 KB no primeiro turno de uma sessão. O cache do modelo o mantém depois. |

Use `/rbi` quando quiser o prompt limpo e o trabalho planejado para o tempo de execução. Deixe o superpowers agir quando você descrever uma ideia e quiser uma conversa de desenho. Se os dois discordarem num prompt que começa com `/rbi`, o Hermes segue o `/rbi` e as regras do dono (SOUL.md e a lista de bloqueio). O plugin não amplia nenhuma permissão. Para removê-lo, apague o bloco dele e as duas entradas de lista no `hermes.nix`. O `/rbi` fica, porque não precisa do plugin.

Limites tirados dos playbooks da lista: `agent.max_turns = 60`; no máximo 2 subagentes ao mesmo
tempo, com 50 iterações cada e um nível só; `tool_loop_guardrails.hard_stop_enabled`; sem checagem de
atualização (quem atualiza é o Nix) e sem métricas compartilhadas.

Do plano da [#88](https://github.com/piabrota/nix-os/issues/88) (onda 1), adiados, com o motivo:
o bubblewrap (oficial, 1.3.0) esconde o `~/.config/gh` de todo comando no sandbox, e é ali que o
`hermes-github.nix` grava o token do gh, então o `gh` para de funcionar; o limite padrão de 256 MB
de espaço de endereçamento por comando também derruba o omp e outros programas grandes. Ele precisa
do `GH_TOKEN` passado de outro jeito e de um ensaio no piabrota2 antes. O cronwatch e o
cron-status-alert não são necessários: desde a 0.22.4 o Hermes manda um aviso de falha por
incidente de um job do cron para o destino do job (`failure_deliver`,
`cron.failure_repeat_alert_hours`), e os dois plugins só alertam no Feishu e no Discord. O backup do
`$HERMES_HOME` precisa de uma chave pública `age` do dono; é um PR à parte, com `hermes backup` e um
timer do systemd no lugar de um plugin em shell.

Ficaram de fora, com o motivo: cronalytics (pede um diretório de plugin com escrita), rtk-hermes (a
ordem do hook dele com a lista de bloqueio não foi testada), agentburn (a skill roda `uvx`, um
download sem versão fixa), hermes-lcm e os provedores de memória (pesados demais para 1 GB, ou pedem
um servidor ou uma nuvem), e tudo que pede Node, API paga ou painel web, ou não tem licença. Nada na
lista cobre alertas brasileiros, balneabilidade ou ciência do mar: essas são skills próprias do
piabrota, ainda por escrever.

## dsh, o trabalhador de código no DeepSeek Flash

O [DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness) (`dsh`, MIT; o pacote
`deepseek-harness` do nixpkgs) é o agente de código do próprio DeepSeek. Enquanto o modelo é o
`deepseek-v4.1-flash` (o padrão), o Hermes passa a ele toda tarefa que escreve ou revisa código
pela skill `hermes-dsh`. O wrapper é o `dshWrapped` (`dsh/wrapper.nix`): aponta o dsh para a rota
OpenCode Go `https://opencode.ai/inference/go/openai/v1`, modelo `deepseek-v4.1-flash`, raciocínio
`high`, move o `OPENCODE_GO_API_KEY` para `OPENCODE_API_KEY` e entrega um patch de perfil só de
leitura montado a partir de `hermes/dsh-append-system.md`. As tarefas ficam em
`/var/lib/hermes/workspace/dsh-tasks/`; o console é o `dsh-run`, e o `dsh-stream` transforma os
eventos JSON em linhas do chat. Uma execução ocupa cerca de 300 MiB e dura no máximo 35 minutos.

O dsh roda no sandbox `workspace-write` dele e com `--approval-policy never`; as regras da tarefa
carregam as proibições (nada de commit, push, `gh`, instalação, `sudo`, segredos). Diferente do omp,
o dsh não tem uma lista de bloqueio de bash no estilo do `omp.yml`: a lista do Hermes vê apenas o
comando externo `dsh`, então o sandbox e as regras da tarefa são a proteção. O procedimento é
`hermes/skills/hermes-dsh/SKILL.md`. O modelo, o raciocínio e o provedor ficam em
`dsh/wrapper.nix`; mudar ali é um deploy.

## omp, o trabalhador de código nos outros modelos

O [oh-my-pi](https://github.com/can1357/oh-my-pi) (omp, MIT, da Stencil Labs, um fork do Pi de
Mario Zechner) é um agente de código de terminal, em Bun com partes nativas em Rust. Quando o
modelo não é o `deepseek-v4.1-flash`, o Hermes passa a ele toda tarefa que escreve ou revisa código
pela skill `hermes-omp` (`hermes/skills/hermes-omp/SKILL.md`, a terceira entrada de
`skills.external_dirs`): o Hermes cria um branch `hermes/*`, escreve a tarefa num arquivo em
`/var/lib/hermes/workspace/omp-tasks/`, roda `omp -p --max-time 15m` na cópia de trabalho, lê o
diff e então ele mesmo faz o commit, o push e o pull request. O omp nunca faz push. Como ver e
ajustar cada camada: [HERMES-OMP.ptBR.md](HERMES-OMP.ptBR.md).

- **Versão.** O `omp/package.nix` usa o binário de release da tag `v18.16.0` (`omp-linux-x64`,
  fixado pelo hash), e não o flake. Do código-fonte, o omp é um build de Rust (fat LTO) e bun2nix
  com o nixpkgs próprio dele. Nenhum cache binário tem esse build, e ele levava uns 20 minutos no
  runner. O binário só precisa da glibc, e o autoPatchelf ajusta o interpretador. A atualização
  semanal do flake não move o binário, então uma versão nova é um PR que muda `version` e `hash`.
  A VPS não compila nada.
- **O wrapper.** O `omp` no PATH do Hermes é um wrapper (`ompWrapped` no `hermes.nix`). Ele aponta
  o omp para `hermes/omp.yml` como overlay de configuração. O arquivo é só leitura na store e vale
  mais que o `config.yml` do próprio omp e que o `.omp/` de um repositório clonado. O wrapper passa
  o `OPENCODE_GO_API_KEY` como `OPENCODE_API_KEY` (o nome do omp para a chave do OpenCode Go,
  docs/providers.md na v18.16.0) e desliga as variáveis de credencial do Claude. Ele também
  desliga o OpenTelemetry, os títulos e os kernels de eval.
- **A lista de bloqueio dele.** A lista de bloqueio e o tripwire do Hermes veem só o comando `omp`
  de fora. Por isso o `hermes/omp.yml` dá à ferramenta bash do omp as regras que importam: sem
  `git push`, sem `gh`, sem instalações, sem `sudo`, sem `curl` ou `wget`, sem leitura dos segredos
  ou do ambiente. As pastas do estado do Hermes, dos segredos, o `~/.ssh` e a configuração do `gh`
  são restritas, o que no modo print quer dizer recusadas.
- **Memória.** O omp roda no cgroup do Hermes (`MemoryMax=8G`). O LSP, os kernels de Python e JS,
  o backend de memória, o advisor e o navegador estão desligados. O wrapper inicia o omp com
  `choom -n 500`, então o OOM killer do kernel para o omp antes do gateway.
- **Modelos.** O `deepseek-v4.1-flash` pelo `opencode-go` para o trabalho, para os subagentes (`task`) e
  para os papéis laterais (`smol`, `commit`, `tiny`, `memory`, `advisor`, `judge`). O nível de
  raciocínio fica fixo em `high`. Não há fallback,
  então nenhum papel chega a outro provedor ou a um modelo local.
- **Prompt.** O wrapper acrescenta o `hermes/omp-append-system.md` ao prompt de sistema do omp:
  diffs pequenos, uma verificação declarada, nenhuma afirmação de "pronto" sem saída, nenhum commit
  nem push. O omp lê o arquivo nesse caminho, e um caminho na linha de comando desliga a busca dele
  por `APPEND_SYSTEM.md`, então um repositório clonado não troca essas regras (`main.ts` e
  `system-prompt.ts` na v18.16.0).

Não conferido antes do merge: o pico de memória do omp na máquina, e se a chave do OpenCode Go
funciona pelo `OPENCODE_API_KEY` do omp. Depois do deploy, rode uma tarefa e
leia `systemctl show hermes-agent -p MemoryPeak`.

## As ferramentas pirsig do dono

O servidor MCP `pirsig` (`piabrota pirsig-mcp`, `scala/pirsig/`) manda smart notes e leituras de
vídeo para o piabrota/pirsig como pull requests em branches `hermes/*`. O modelo vê as ferramentas
dele como `mcp__pirsig__...`; as skills `pirsig-smart-notes` e `pirsig-video-indexer` dizem como
usá-las. Elas precisam do yt-dlp (`yt-dlp-light`) e do GitHub App abaixo. Veja
[HERMES-PLUGINS.md](HERMES-PLUGINS.md) (em inglês).

## Ações na máquina depois do merge

Os scripts viraram comandos de um binário só (`scala/README.md`) em 2026-11-14. Uma coisa na
máquina não está neste repositório e não muda com o deploy:

- **O job do cron do feed.** Ele fica no estado do Hermes, não aqui (docs/FEEDS.ptBR.md). Ele
  rodava o `scripts/feed-build.py`, que o deploy remove. Aponte o job para o
  `scripts/feed-build.sh` (peça ao Hermes no chat, com a skill `hermes-cron`) e confira a próxima
  execução.

As ferramentas do pirsig agora são `mcp__pirsig__...`, e as skills delas, `pirsig-smart-notes` e
`pirsig-video-indexer`. Uma nota na memória do Hermes que cite as ferramentas dos plugins antigos
ou as skills `pirsig-notes:smart-notes` e `pirsig-videos:video-indexer` precisa dos nomes novos.

## Configurar uma vez na máquina

Sem o arquivo de segredos, a ativação só avisa (`cannot read environmentFile`) e o gateway sobe sem
plataforma nenhuma, rodando só as tarefas agendadas. Um deploy nunca falha por isso.

1. Na piabrota2, rode `sudo -u hermes -H nix run github:NixOS/nixpkgs/nixos-unstable#qwen-code`. No Qwen Code, abra `/auth`, selecione Qwen Account with Subscription e entre na conta Qwen Plus. Confirme que o helper funciona sem imprimir o token: `sudo -u hermes -H piabrota qwen-plus-token >/dev/null`. Se o login da assinatura expirar ou sumir, entre novamente.
   Guarde também a chave do OpenCode Go: o wrapper do omp e o agente de código dsh ainda a usam.
   Guarde também o token do Claude se ele já está no arquivo: o wrapper do omp e as cadeiras do
   openrig.nix ainda o leem.
2. Entre no Codex como usuário `hermes` para habilitar a alternativa: `sudo -u hermes -H hermes auth add openai-codex --type oauth`. Confirme que aparece em `sudo -u hermes -H hermes auth list`. O Hermes já inclui o provedor; não precisa instalar o binário Codex. Sem esse login, o Qwen será a única rota de modelo disponível.
3. Crie um bot na plataforma que você quer. No Telegram: fale com o
   [@BotFather](https://t.me/BotFather), `/newbot`, e guarde o token. Seu ID numérico vem do
   [@userinfobot](https://t.me/userinfobot).
4. Na máquina, escreva o arquivo (cole as linhas e termine com Ctrl-D):

   ```console
   ssh h0ffmann@hermes.piabrota.art
   sudo install -m 600 /dev/stdin /var/lib/hermes-secrets/hermes.env
   OPENCODE_GO_API_KEY=...
   CLAUDE_CODE_OAUTH_TOKEN=sk-ant-oat01-...   # só as cadeiras de Claude Code do OpenRig o leem
   TELEGRAM_BOT_TOKEN=123456:ABC...
   TELEGRAM_ALLOWED_USERS=<seu ID numérico>
   GITHUB_TOKEN=github_pat_...   # opcional: só leitura, para a skill github
   ```

   No lugar do Telegram: `DISCORD_BOT_TOKEN` e `DISCORD_ALLOWED_USERS`, ou `SLACK_BOT_TOKEN`,
   `SLACK_APP_TOKEN` e `SLACK_ALLOWED_USERS` (os nomes vêm do `.env.example` do projeto). Sem uma
   lista de usuários permitidos, o gateway recusa todo mundo (`GATEWAY_ALLOW_ALL_USERS` é `false`
   por padrão).
5. Quem copia esse arquivo para o `.env` do Hermes é a ativação do sistema, não o serviço. Rode a
   ativação de novo e reinicie:

   ```console
   sudo /run/current-system/bin/switch-to-configuration switch
   sudo systemctl restart hermes-agent
   ```

   O mesmo vale toda vez que você mudar o arquivo. O próximo deploy também copia.

## Discord

O extra `messaging` do Hermes já tem o discord.py; o Discord só precisa de um bot e de duas linhas
no arquivo de segredos. Pelo guia do projeto (`website/docs/user-guide/messaging/discord.md` no
commit fixado):

1. No [Discord Developer Portal](https://discord.com/developers/applications): **New
   Application**, depois **Bot**. Em **Privileged Gateway Intents**, ligue **Message Content
   Intent** e **Server Members Intent** (sem a primeira, o Discord recusa a conexão). **Reset
   Token** e guarde o token.
2. Convide o bot para o seu servidor: **Installation** (ou OAuth2), escopos `bot` e
   `applications.commands`, permissões 309237763136 (ver, enviar, embeds, arquivos, histórico,
   threads, reações; sem voz).
3. Seu ID de usuário: no Discord, **Configurações → Avançado → Modo Desenvolvedor** ligado, depois
   clique com o botão direito no seu nome, **Copiar ID do usuário**.
4. Na máquina, acrescente ao `/var/lib/hermes-secrets/hermes.env` (`sudo nano`):

   ```text
   DISCORD_BOT_TOKEN=...
   DISCORD_ALLOWED_USERS=<seu ID de usuário>
   ```

   Depois rode `sudo /run/current-system/bin/switch-to-configuration switch && sudo systemctl
   restart hermes-agent`. O log diz quando o Discord conecta.

Num canal de servidor, ele só responde quando é @mencionado, numa thread própria; numa DM, sempre.
Ele nunca menciona `@everyone`, `@here` nem um cargo (é o padrão, e o `SOUL.md` diz isso). O
`hermes.nix` limita os anexos a 20 MiB, como no Telegram. Mande `/sethome` no canal onde os
resultados agendados devem chegar.

## Escrita no GitHub

Quando o dono pede, o Hermes clona um repositório, trabalha num branch `hermes/*`, dá push nele e
abre um pull request, como **piabrota-hermes[bot]**, o GitHub App dele. Ele nunca faz merge: quem
faz é o dono. O `hermes-github.nix` guarda a chave do App só para o root e entrega ao Hermes tokens
de uma hora. A
unit `hermes-github-token` gera esses tokens a cada 45 minutos para piabrota, marola-dev e
h0ffmann, com os direitos de contents, pull requests e issues (não workflows). O `git` recebe o
token por um credential helper que escolhe a conta pelo dono do repositório, e o `gh` também.
O Hermes pode dar push em qualquer branch (pedido do dono, 2026-11-20): o `hermes/dangerous-patterns.yaml`
continua bloqueando merges, force-push, exclusões de branch e pushes em massa, e um ruleset em cada
branch padrão bloqueia o push nele no próprio GitHub. Sem o
arquivo da chave, a unit não faz nada. Em dois repositórios do marola o Hermes age como
marola-pr-bot[bot] quando `piabrota.openrig.marola.enable` está ligado (`marola-bot.nix`,
[OPENRIG.md](OPENRIG.md), em inglês).

1. **Crie o App** (uma vez): github.com/organizations/piabrota/settings/apps → **New GitHub App**.
   Nome `piabrota-hermes`, qualquer homepage (piabrota.art), **Webhook** desligado. Permissões de
   repositório: **Contents** leitura e escrita, **Pull requests** leitura e escrita, **Issues**
   leitura e escrita, Metadata leitura; mais nada (sem Workflows, sem Administration). Onde pode ser
   instalado: **Any account**, para entrar também no marola-dev e no h0ffmann.
2. **Gere uma chave privada** na página do App (baixa um `.pem`), e anote o **App ID**.
3. **Instale** (página do App → **Install App**) no piabrota, no marola-dev e no h0ffmann, em todos
   os repositórios ou só nos que o Hermes pode mexer.
4. **Proteja os branches padrão**: em cada organização, Settings → Rules → Rulesets → **New branch
   ruleset**, alvo o branch padrão, **Restrict deletions**, **Block force pushes**, **Require a
   pull request before merging**, sem exceção para o App. Assim o GitHub recusa um push na `main`
   mesmo se a lista de bloqueio deixar passar algum.
5. **Ponha a chave na máquina** (no seu computador, depois na VPS):

   ```console
   base64 < piabrota-hermes.*.private-key.pem | tr -d '\n'   # no seu computador: copie a saída
   sudo install -m 600 /dev/stdin /var/lib/hermes-secrets/github-app.env   # na VPS, e cole:
   GH_APP_ID=<o App ID>
   GH_APP_PRIVATE_KEY_B64=<a linha em base64>
   ```

   Termine com Ctrl-D, depois rode `sudo systemctl start hermes-github-token` e
   `journalctl -u hermes-github-token` (uma linha por conta: "token for one hour"). Apague o `.pem`
   do seu computador quando funcionar; dá para gerar outro quando quiser.

Depois peça no Telegram ou no Discord: "abre um PR em piabrota/nix-os que …". O Hermes responde com
o link. Se você tinha posto um `GITHUB_TOKEN` só de leitura, tire-o do `hermes.env`: o App substitui
esse token.

## Conferir

```console
systemctl status hermes-agent
journalctl -u hermes-agent -n 100
hermes status
hermes doctor
```

`just remote-hermes-check` (do seu computador, como `h0ffmann`; `piabrota hermes-check`, `scala/scripts/HermesCheck.scala`) confere
de uma vez, só lendo, os complementos do último deploy: a unit e a hora em que subiu, cada plugin
ligado e habilitado, as skills `hermes-omp`, `kvm4-health` e `hermes-manim`, `omp --version`, `yt-dlp --version` e `manim --version`, e erros de plugin
no journal. Imprime `FAIL` para cada parte que falta e nunca lê os segredos.
`just remote-health` mostra a saúde de uma máquina (`hermes/skills/kvm4-health`): memória, disco, CPU e
cada unit do Hermes contra o `MemoryMax` dela. Ele pergunta à KVM 1 (`piabrota.art`, ou `DEPLOY_HOST`).
Para a outra máquina, passe o host como segundo argumento: `just remote-health h0ffmann <endereço>`.
Uma unit que a máquina não roda não é um achado. O journal só avisa acima do teto de 200 MiB dele
(`KH_JOURNAL_MIB=220`). Saída 1 quer dizer uma linha `WARN` ou `CRIT`; a receita então diz isso.

O log diz quais plataformas conectaram; "No messaging platforms enabled" quer dizer que o `.env`
não tem token de plataforma. Dois avisos são esperados: o "Opus codec not found" do adaptador do
Discord (a voz ficou de fora) e o do plugin da lista de bloqueio, que diz não poder gravar o hash
de integridade ao lado de um arquivo da store (a lista é somente leitura de propósito). Para ver
se um deploy valeu, compare `systemctl show hermes-agent -p ActiveEnterTimestamp` com a hora do
deploy: a unit reinicia quando suas entradas mudam, depois que o trabalho em andamento termina
(veja "Ajustes de execução"), então a hora pode vir até 10 minutos depois do deploy.

## O painel web

O Hermes tem o próprio painel de administração no navegador, o `hermes dashboard`: sessões,
tarefas de cron, skills, servidores MCP, a configuração, os logs e uma aba Chat que roda a TUI do
Hermes num terminal no navegador. O app web faz parte do pacote do Hermes que o `hermes.nix`
instala, então não acrescenta download. O `hermes-web.nix` o liga com o `backend.mode = "dashboard"`
do módulo do upstream:

- **A unidade `hermes-backend`**, um segundo processo ao lado do gateway, com o mesmo usuário,
  pacote e `HERMES_HOME`. Ela escuta em `127.0.0.1:9119`; o firewall nunca abre essa porta.
  `MemoryMax=2G`, já que a aba Chat roda um agente nessa unidade.
- **O nginx é o portão**, em `hermes.piabrota.art`: Let's Encrypt (HTTP responde com
  redirecionamento), basic auth do HTTP contra um arquivo bcrypt na máquina, no máximo 10
  requisições por segundo por endereço (rajada de 60). O login do próprio upstream fica desligado:
  escutar em loopback não o liga, e o upstream diz que o provedor de usuário e senha dele é só para
  rede confiável.
- **O que o nginx muda no caminho.** O backend recusa um `Host` ou um `Origin` de WebSocket que não
  seja o endereço de loopback dele (a proteção contra DNS rebinding), então o nginx manda
  `Host: 127.0.0.1:9119` e nenhum `Origin`, `X-Forwarded-For` ou `Authorization`. Antes disso, o
  nginx recusa (403) toda requisição cujo `Origin` não seja `https://hermes.piabrota.art`, para que
  outro site não use o login de basic auth do navegador para escrever.
- **Nenhum segredo chega ao navegador.** `POST /api/env/reveal` (mostra um valor do `.env`) é
  recusado, e toda escrita em `/api/env` também: a ativação escreve o `.env` a partir do arquivo de
  segredos em cada deploy, então uma edição ali se perde de todo jeito. `GET /api/audio/voice-config`
  também é recusado: ele entrega ao navegador uma chave de STT ou TTS na nuvem quando há um provedor
  de voz. A página ainda lista os nomes das variáveis, com os valores ocultos.
- **O Nix é dono da configuração.** Uma mudança feita na página Config dura só até o próximo
  deploy escrever o `config.yaml` de novo. Mude o `hermes.nix` num PR.
- **A aba Documentation mostra a página do piabrota**, `hermes-web/docs/index.html`, e não a
  documentação da Nous Research. O upstream abre `https://hermes-agent.nousresearch.com/docs/` num
  iframe, um literal no bundle JS. O nginx troca esse endereço por `/piabrota-docs/` no caminho
  (`sub_filter`) e serve esse diretório do store, atrás da mesma basic auth; só essa location manda
  `X-Frame-Options: SAMEORIGIN`, para a aba poder abrir a página, e o resto do dashboard fica com
  `DENY`. O `checks.hermes-docs-url` falha quando uma
  atualização do Hermes muda o endereço. A página tem a cara do www.piabrota.art: um arquivo só, com o CSS dentro, que carrega as fontes do site no Google Fonts. Para mostrar outra página, edite o arquivo ou aponte
  `piabrota.hermesWeb.docs` para outro diretório com um `index.html`. Os assets do bundle ficam em
  cache como imutáveis: depois do primeiro deploy, recarregue o dashboard uma vez sem cache
  (Ctrl+Shift+R).
- **O painel usa a cara do piabrota.** O `hermes/dashboard-themes/piabrota.yaml` é o tema do painel,
  e o `hermes/skins/piabrota.yaml` é a skin da TUI. A aba Chat embute a TUI, e a TUI pega as cores
  da skin, não do tema. Os dois arquivos usam os tokens escuros do `site/DESIGN.md`. O `hermes.nix`
  os instala com `hermesHomeFiles` e põe `dashboard.theme` e `display.skin` em `piabrota`. O tema
  carrega Fjalla One, Inter e JetBrains Mono do Google Fonts (`fontUrl`). Um tema escolhido no
  painel dura só até o próximo deploy escrever o `config.yaml`.
- **A aba Chat exige o grupo `hermes` privado.** O upstream recusa o socket de controle do gateway
  quando o grupo do diretório com escrita para o grupo tem um membro além do dono. Se a aba Chat
  mostrar "retrying", rode `sudo -u hermes hermes gateway status` e confira que mais ninguém está
  no grupo: `getent group hermes` não pode listar nenhum membro.

### Ligar

Faça os dois passos abaixo antes do merge do PR que o liga. Sem o registro de DNS, o pedido ACME
falha no deploy, e o deploy-rs volta a máquina para a versão anterior.

1. **DNS.** Um registro `A` `hermes.piabrota.art` com o IPv4 da KVM 4 (e um `AAAA` só se a
   KVM 4 tiver IPv6). Confira: `dig +short hermes.piabrota.art`.
2. **O arquivo de senha.** Na máquina, gere uma linha bcrypt com uma senha longa e aleatória.
   Guarde a senha no seu gerenciador de senhas; ela não fica guardada em nenhum outro lugar:

   ```console
   ssh h0ffmann@hermes.piabrota.art
   sudo install -d -m 750 -o root -g nginx /var/lib/hermes-web-secrets
   pw=$(LC_ALL=C tr -dc 'a-z0-9' </dev/urandom | head -c 40)
   [ ${#pw} -eq 40 ] && echo "$pw" && \
   nix shell nixpkgs#apacheHttpd -c htpasswd -nbB -C 12 owner "$pw" \
     | sudo install -m 640 -o root -g nginx /dev/stdin /var/lib/hermes-web-secrets/htpasswd
   curl -s -o /dev/null -w '%{http_code}\n' -u "owner:$pw" https://hermes.piabrota.art/   # 200
   curl -s -o /dev/null -w '%{http_code}\n' -u 'owner:' https://hermes.piabrota.art/      # 401
   unset pw
   ```

   Copie a senha que o `echo` mostra para o gerenciador de senhas. Ela só tem letras e
   algarismos, então nenhum caractere muda na cópia. A máquina não tem `openssl`: não use
   `openssl rand`. Se `pw` ficar vazia, o `htpasswd` grava um arquivo que aceita senha vazia.
   A conferência do tamanho impede isso, e o último `curl` tem de mostrar 401. Se mostrar 200,
   apague o arquivo na hora.

   O deploy também cria o diretório. Sem o arquivo, o nginx responde 500 a toda requisição, então
   o painel fica fechado até o arquivo existir. Mudar o arquivo não precisa de deploy.

Depois abra `https://hermes.piabrota.art` e entre como `owner`.

### Conferir e desligar

- `systemctl status hermes-backend` e `journalctl -u hermes-backend` na máquina.
- `curl -s -o /dev/null -w '%{http_code}\n' https://hermes.piabrota.art/` dá `401` sem a senha.
- **Desligar:** `piabrota.hermesWeb.enable = false` no `hosts/piabrota2/default.nix`, num PR.
- **Levar para outra máquina:** ligue a opção na máquina que roda o Hermes e aponte o registro de
  DNS para ela antes.

## A página /hermes

A página [www.piabrota.art/hermes](https://www.piabrota.art/hermes) mostra esta configuração em
YAML simples, não em Nix. Ela mostra as opções que o `hermes.nix` grava no `config.yaml` e como a
unit roda: o pacote, os extras, os limites, os plugins, os arquivos e o commit fixado do upstream. O
herói e o YAML da unit também mostram a tag de release, lida do `flake.lock`
(`nodes.hermes-agent.original.ref`, por exemplo `v0.23.0`), com um link para essa release. O
build do site lê esses dados do sistema avaliado (`site/hermes.nix`). Por isso a página muda a cada
merge que muda o `hermes.nix`. A página mostra a configuração que o último deploy da `main` aplica.
Ela não confere a unit ao vivo: para isso, veja "Conferir".

A tag do `flake.lock` e o `hermesVersion` do `hermes.nix` precisam concordar. Se diferirem, o build
do site para com `flake.lock pins <tag> but hermes.nix says <version>`.

Nenhum segredo chega à página. O site nunca lê os arquivos de ambiente e não cita o nome deles. Uma
chave que cita token, chave, segredo, senha ou usuários permitidos sai antes do build, e o build
para se o nome de um segredo passar. Os caminhos da store mantêm o nome e perdem o hash.

## Atualizar e desligar

- **Atualizar:** o pin é uma tag de release. Uma release nova é um PR com três mudanças: a tag no
  `flake.nix` (`hermes-agent.url`), o `nix flake update hermes-agent` e o `hermesVersion` no
  `hermes.nix` (e o selo no `README.md`). O PR semanal do `flake-update.yml` não move este input. O CI
  constrói o PR com a diferença do closure (`dix`); o merge faz o deploy. Se a tag e o
  `hermesVersion` diferirem, o build do site para, então mude os dois no mesmo PR.
- **Desligar:** tire o `../../hermes.nix` dos `imports` do host (`hosts/<nome>/default.nix`) num PR. O deploy para e
  remove a unit; `/var/lib/hermes` e `/var/lib/hermes-secrets` ficam na máquina até alguém apagar.

## Fontes e o que não foi conferido

- [NousResearch/hermes-agent](https://github.com/NousResearch/hermes-agent): `flake.nix`,
  `nix/nixosModules.nix`, `nix/moduleCommon.nix` (opções, a ativação que junta os
  `environmentFiles` no `.env`), `nix/packages.nix` (`minimal`, `full`, `messaging`),
  `hermes_cli/auth.py` (o `OPENCODE_GO_API_KEY` no provedor `opencode-go`), `.env.example`, e
  [a página de Nix](https://hermes-agent.nousresearch.com/docs/getting-started/nix-setup), lidos em
  2026-11-02.
- Visto rodando na máquina em 2026-11-03: a unit ativa, `MemoryMax` de 1 GiB, `CPUWeight` 50 e
  cerca de 350 MiB em uso numa leitura, com o Telegram conectado em modo polling. Uma leitura não
  é um pico: o uso sob carga e o tamanho do closure na VPS não foram medidos.
