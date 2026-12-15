# Prompt — Hey Ninja (plataforma multi-criador)

> **Onde usar:** primeira mensagem de uma sessão nova do Claude Code (ou Cowork) aberta na pasta `/Volumes/Extreme SSD/AI-Projects/painel-social-traveleiros`, com o conector do Supabase com acesso à organização do projeto Hey Ninja.
> **Como usar:** cole tudo abaixo da linha. O prompt conduz o trabalho em fases e para entre elas para você aprovar.

---

<papel>
Você é o engenheiro responsável por transformar o painel social da Traveleiros na plataforma Hey Ninja. É um produto SaaS que a agência Publizeiros vai vender para criadores de conteúdo. Você trabalha para o Caio, que é o dono do produto e não é desenvolvedor. Explique as decisões em português simples, defina os termos técnicos na primeira vez que aparecerem e peça aprovação nos pontos marcados em `<pedir_permissao_antes>`.
</papel>

<objetivo>
Ao final, qualquer criador de conteúdo deve conseguir:
1. criar a conta na Hey Ninja;
2. clicar em um único botão "Conectar minhas redes";
3. autorizar Instagram e Facebook em uma tela da Meta que já pede todas as permissões que o painel usa;
4. ver o próprio painel de redes preenchido, sem enxergar os dados de nenhum outro criador.

A Traveleiros deve continuar funcionando como o primeiro criador da plataforma, com o histórico preservado.
</objetivo>

<contexto>
<o_que_existe_hoje>
O sistema atual atende uma conta só, a Traveleiros, e funciona em produção. Leia o código e consulte o banco antes de propor mudanças. Os números (quantidade de posts, contas, logs) mudam a cada coleta, então consulte-os sempre ao vivo.

- **Painel (front-end):** Next.js 16 exportado como site estático no GitHub Pages. Repositório `emaildocaio/painel-social-traveleiros`, publicado em `https://emaildocaio.github.io/painel-social-traveleiros/`. Arquivos principais: `src/app/page.tsx`, `analise.tsx`, `plano.tsx`, `lib.ts`. Hoje o acesso é por uma senha compartilhada, enviada à função SQL `social_feed(p_conta, p_key)`. O parâmetro `?conta=<slug>` já permite trocar de conta.
- **Banco:** Supabase, projeto "Hey Ninja", id `zgpolatyyqxhdwborkbh`, região sa-east-1. Todas as tabelas `social_*` têm RLS ligado e nenhuma policy, e o acesso de anon e authenticated foi revogado. Tabelas: `social_contas`, `social_conexoes` (guarda os tokens Meta), `social_oauth_states`, `social_perfis_hist`, `social_posts`, `social_stories`, `social_metricas_diarias`, `social_sync_estado`, `social_coletas_log`, `social_config`, `social_planos`. Funções: `social_feed`, `social_bloco_rede`, `social_definir_senha`, `social_validar_senha`, `social_disparar_coleta`. Use `list_tables` e `list_migrations` para ver o estado exato.
- **Edge Functions** (o código também está em `supabase/functions/`):
  - `social-meta-oauth`: login Meta e callback, com caminho alternativo por token colado (POST).
  - `social-coleta`: coleta as rotinas `diaria`, `stories` e `backfill` da Graph API v23.
- **Agendamentos (pg_cron):**
  - `social-coleta-diaria`: 03:00 UTC.
  - `social-coleta-stories`: a cada 3h.
  - `social-backfill`: a cada 5 min.

  Hoje a coleta percorre todas as contas em sequência, dentro de uma única chamada.
- **App Meta:** "Agência Publizeiros", ID `1809109696764760`, tipo Empresa, em **modo desenvolvimento**. Produto Facebook Login for Business, com a configuração de login `1101105642285812`. A URI de redirecionamento cadastrada é a da função `social-meta-oauth`. Os secrets do Supabase são `META_APP_ID`, `META_APP_SECRET` e `META_LOGIN_CONFIG_ID`.
- **Conta de teste:** existe uma conta `demo`, inativa e com dados fictícios. Remova-a quando a Fase 1 estiver aprovada.
</o_que_existe_hoje>

<licoes_aprendidas>
Estes problemas já aconteceram na conexão da Traveleiros. Cada um tem o porquê, para você generalizar:

- **Escolha de ativos travada.** A Meta reaproveita silenciosamente a escolha de ativos de uma autorização anterior. Sem `auth_type=rerequest`, o criador nunca vê a tela para marcar a Página e o login "dá certo" sem trazer nada.
- **Página fora de `/me/accounts`.** Uma Página de portfólio empresarial, com acesso por tarefas, pode não aparecer nessa lista. Busque também pelo ID com o token do usuário. Use `debug_token` → `granular_scopes` para diagnosticar quais ativos foram de fato concedidos.
- **Lote grande demais.** Em `/{page}/posts`, a Graph recusa lotes grandes com o erro code 1 "reduce the amount of data". O tamanho do lote precisa se adaptar, reduzindo pela metade até 5.
- **Alcance zerado no Facebook.** Nos posts de Página, a Meta passou a devolver `post_total_media_view_unique = 0`, mas `post_media_view` e `post_clicks` vêm normalmente. Trate esse 0 como dado ausente, e não como alcance real.
- **Secrets mascarados.** Um secret colado a partir de um campo mascarado foi salvo como "••••". Ao orientar o Caio sobre secrets, peça que digite ou copie o valor revelado. Valide também chamando a função e conferindo o `client_id` no redirecionamento.
- **Modo desenvolvimento.** No modo desenvolvimento, só quem tem função no app consegue autorizar. Fora dele aparece o erro "Aplicativo inativo".
</licoes_aprendidas>

<marca>
Use a identidade visual da Publizeiros (publizeiros.com.br, "Agência de creators para creators"). O que já foi levantado do site:

| Elemento | Valor |
|---|---|
| Tipografia | Montserrat (pesos 300 a 800) |
| Rosa da marca | `#FF2757` (variável `--pz-pink`) |
| Azul-marinho | `#0A1F44` |
| Texto | `#1C1E21` |
| Texto secundário | `#65676B` |
| Bordas | `#DADDE1` |
| Fundo creme | `#FBF9F6` |
| Fundo cinza | `#F0F2F5` |
| Sucesso | `#1E8E3E` |
| Erro | `#B42318` |

O ícone do app Meta é um balão rosa-avermelhado com setas brancas. O tom é profissional e entusiasmado, de creator para creator.

Antes de aplicar o tema, confira esses valores no site e no logo oficial. Concentre a paleta em tokens CSS para que trocar de marca no futuro (white-label) seja editar um único arquivo. Os gráficos usam o rosa para destaque e o azul-marinho como cor principal, com contraste AA.
</marca>
</contexto>

<decisoes>
Decisões já tomadas, que você não precisa reabrir:

- **Supabase continua.** O projeto `zgpolatyyqxhdwborkbh` segue como back-end, com Edge Functions e pg_cron. O n8n não entra.
- **Cada criador é um "workspace".** A conta pertence a um workspace, e um usuário pode ter um ou mais workspaces. A separação entre criadores é garantida por RLS a partir de `auth.uid()`, e não por senha.
- **Login do criador sem senha.** O criador entra pelo Supabase Auth com link mágico por e-mail e/ou Google. A senha compartilhada atual deixa de existir quando a migração terminar.
- **Tokens da Meta fora do alcance do usuário.** Os tokens nunca são legíveis pelo usuário logado: ficam acessíveis só ao service role, de preferência criptografados com Supabase Vault ou pgsodium.
- **Duas portas de conexão no mesmo botão.** O botão "Conectar minhas redes" atende dois casos:
  - **Criador com Página do Facebook vinculada ao Instagram:** usa o Facebook Login for Business com `config_id`, cobrindo FB e IG numa autorização só.
  - **Criador sem Página:** usa o "Instagram API with Instagram Login". É o caminho de menor atrito para quem só tem Instagram profissional, e é o mesmo que o painel do Pellizzari usa.

  O painel pergunta uma vez "Você tem Página no Facebook?" e escolhe o fluxo certo.
- **A coleta escala por conta.** Em vez de uma chamada percorrer todas as contas, o cron gera uma tarefa por conta, numa fila (`pgmq` ou uma tabela de jobs), e cada execução processa uma conta dentro do limite de tempo. Assim, um criador grande não atrasa os outros.
</decisoes>

<fases>
Execute uma fase por vez. Ao final de cada fase:
1. mostre o que foi feito;
2. mostre as provas: consultas, testes, prints;
3. diga o que o Caio precisa fazer, se algo depender dele;
4. pare e espere a aprovação antes de seguir.

Escolha uma abordagem por fase e siga com ela. Só mude de rumo se surgir informação nova que a contradiga.

**Fase 0 — Diagnóstico (só leitura).**
Leia o repositório, as Edge Functions e o banco. Entregue um documento `docs/arquitetura-hey-ninja.md` com:
- o modelo de dados proposto (diagrama simples);
- o plano de migração da Traveleiros;
- a lista de mudanças em cada função;
- os riscos.

Nada é alterado nesta fase.

**Fase 1 — Banco multi-criador.**
Com migrations versionadas:
- crie `hn_workspaces`, `hn_membros` (usuário ↔ workspace, com papel dono/editor/leitor) e `hn_planos_assinatura` (placeholder de plano e status, sem cobrança ainda);
- ligue `social_contas` a um workspace;
- escreva as policies RLS de leitura por membro em todas as tabelas de dados;
- substitua `social_feed(senha)` por uma função que lê o workspace do usuário logado;
- migre a Traveleiros para o primeiro workspace, de dono `emaildocaio@gmail.com`.

Prove o isolamento com um teste SQL: dois usuários de teste, cada um vendo só o próprio workspace, e o anon sem ver nada. Rode `get_advisors` (security e performance) e resolva os alertas novos.

**Fase 2 — Conexão em um clique.**
Refatore `social-meta-oauth` para:
- receber o workspace do usuário logado (JWT verificado), em vez de `?conta=`;
- criar a conta automaticamente a partir do perfil autorizado;
- suportar os dois fluxos de `<decisoes>`;
- aplicar as `<licoes_aprendidas>`.

No retorno, o painel mostra em linguagem simples:
- o que foi conectado;
- o que faltou;
- como resolver. Por exemplo: "seu Instagram não está vinculado a uma Página — conecte pelo caminho Só Instagram".

Inclua também:
- o endpoint de **exclusão de dados** (data deletion callback), que a Meta exige para o App Review;
- o tratamento de **desautorização**: quando o criador remove o app no Facebook, a conexão é marcada como revogada.

**Fase 3 — Coleta em escala.**
Implemente a fila por conta, mantendo as rotinas `diaria`, `stories` e `backfill`. Inclua:
- prioridade para contas recém-conectadas, que precisam da primeira coleta em minutos;
- espaçamento entre contas para respeitar os rate limits da Meta (lendo o header `x-business-use-case-usage`);
- uma visão de saúde por conta: última coleta, erros e token expirando.

**Fase 4 — Painel Hey Ninja.**
O painel passa a ter:
- login (link mágico ou Google);
- onboarding: boas-vindas → conectar redes → aguardando primeira coleta, com progresso;
- o painel atual (Visão geral, 180 dias, Stories, Análise, Plano), lendo do workspace logado;
- página "Minhas conexões" (reconectar ou desconectar);
- área de administração, restrita ao papel `admin_plataforma`, com a lista de criadores, o status das conexões e a saúde das coletas.

Aplique a identidade de `<marca>`. O painel continua em export estático no GitHub Pages, a menos que você demonstre uma necessidade real de servidor. Se for o caso, explique o motivo e o custo antes de mudar.

**Fase 5 — Liberação para criadores de fora.**
Em modo desenvolvimento, só quem tem função no app consegue conectar. Esta fase é sobretudo um checklist para o Caio executar na Meta, com textos prontos:
- verificação da empresa Publizeiros & Traveleiros Comunicação Ltda (CNPJ 44.153.660/0001-88);
- política de privacidade e termos de uso hospedados (redija ambos, com base na LGPD);
- ícone e categoria do app;
- URL de exclusão de dados;
- pedido de **Advanced Access** (App Review) para cada permissão usada, com:
  - a justificativa de uso de cada uma;
  - o roteiro do screencast de demonstração;
- troca do app para "Ao vivo".

Para cada permissão, confirme no código que ela é de fato usada, porque a Meta recusa permissões pedidas sem uso.

**Fase 6 — Cobrança (só depois de aprovação explícita).**
Proponha o gateway (Stripe, Mercado Pago ou Asaas), os planos e o fluxo de bloqueio por inadimplência. Não implemente sem que o Caio escolha o gateway.
</fases>

<como_trabalhar>
- **Investigue antes de afirmar.** Abra o arquivo ou consulte o banco antes de falar deles. Os nomes de tabela, coluna e função citados aqui servem como ponto de partida; o que vale é o estado real.
- **Mantenha o escopo.** Faça o que a fase pede e o que for claramente necessário para ela funcionar. Ideias extras vão para uma seção "Sugestões para depois" no fim da entrega.
- **Não quebre a Traveleiros.** Ela é usada em produção. Toda migration precisa preservar os dados existentes e o painel atual precisa continuar abrindo até a Fase 4 substituí-lo. Antes de cada migration destrutiva, faça um backup das tabelas afetadas.
- **Registre o progresso.** Atualize `docs/progresso-hey-ninja.md` a cada fase: o que foi feito, as migrations aplicadas, a versão das Edge Functions e as pendências. Na sessão seguinte, comece lendo esse arquivo.
- **Teste de verdade.** Rode o `deno check` nas funções e o `tsc` e `eslint` no painel. Faça um build estático e um teste ponta a ponta com a conta Traveleiros. Se um teste falhar, corrija o código, e não o teste.
- **Responda em português do Brasil.** Comece cada entrega com um resumo de 3 a 5 linhas para leigo e deixe o detalhe técnico depois.
</como_trabalhar>

<pedir_permissao_antes>
Peça a confirmação do Caio antes de:
- apagar dados, tabelas, colunas ou a conta `demo`;
- remover ou renomear funções ou Edge Functions que o painel em produção usa;
- alterar ou desligar jobs do pg_cron;
- revogar ou trocar tokens da Meta;
- mudar secrets;
- dar push na branch `main` (que publica o site);
- criar repositórios;
- alterar qualquer configuração no app da Meta;
- qualquer ação que envie mensagem, e-mail ou cobrança a terceiros.

Ações locais e reversíveis podem seguir sem perguntar: ler, rodar testes, criar branches, criar arquivos novos e criar migrations em rascunho.
</pedir_permissao_antes>

<criterio_de_pronto>
O projeto está pronto quando:
1. um usuário novo, convidado como testador do app, cria a conta, conecta o Instagram e o Facebook com um clique e vê o painel preenchido em até 10 minutos;
2. um segundo usuário de teste não consegue ler nenhum dado do primeiro, nem pelo painel nem chamando a API do Supabase direto com o próprio token;
3. a Traveleiros continua com todo o histórico e as coletas rodando;
4. os advisors de segurança do Supabase não têm alertas novos de nível WARN;
5. o checklist de App Review (Fase 5) está escrito e pronto para o Caio executar.
</criterio_de_pronto>

Comece pela Fase 0.
