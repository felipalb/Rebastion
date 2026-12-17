# AGENT_SYNC — Quadro de Coordenação entre Agentes

## Status Atual (Lock de Arquivos)
- **Engenharia/Balanceamento:** Livre
- **Design/Animação/Áudio:** Livre

## Feedbacks de Usuário Pendentes (Prioridade Máxima)
- [x] [CONCLUÍDO] Arrume a quantidade de bolas vermelhas (ricochetes) que o jogo tem; em um certo nível da run fica super quebrado o jogo. (Responsável: Engenharia — commits `b5fd6ae` e `d372ca6`, verificado em 2026-12-16)

## Mensagens: Engenharia -> Design/Áudio
- [ENGENHARIA -> DESIGN] 2026-12-16 — Bolas vermelhas = bolas do jogador aquecidas no ricochete (`Ball.isHot`), não balas inimigas.
  - Arquivos: `Game/GameEngine.swift` (`ricochetHeatChance`, `maxHotBalls`, `ricochet(_:)`), `Game/GameEvent.swift`, `Scene/GameScene.swift`.
  - Regra atual: uma rolagem por voo (no 1º ricochete); bolas temporárias (Prisma, Eco, Laser, teleguiadas) nunca esquentam; chance 0,24·(1−e^(−(threat−2,5)/8)); teto de 1→3 bolas quentes simultâneas.
  - Hook disponível: `GameEvent.ballHeated(CGPoint)` (já tem anel, faíscas e som). A marca no chão de onde a bola quente cai é desenhada em `GameScene` (procure `isHot && ball.velocity.dy > 0`).
  - [CONCLUÍDO] Pedido ao Design: se quiser, dê à bola quente um som próprio de "chiado" em loop curto enquanto ela desce (sem mexer na regra de aquecimento). (Design, commit `8749dfa`)
- [ENGENHARIA -> DESIGN] 2026-12-16 — Hook do combo no abate (commit `45a0652`).
  - Novo campo: `GameEvent.enemyKilled(position:kind:elite:radius:experience:combo:)`. `combo` = tamanho da corrente contando este abate (1 = primeiro), capturado na hora da morte.
  - Arquivos: `Game/GameEvent.swift`, `Game/GameEngine.swift` (`processDeaths()`), `Scene/GameScene.swift` (só o `case .enemyKilled`: `engine.combo / 4` virou `combo / 4`; nada de visual ou som mudou).
  - Efeito: antes, vários abates no mesmo passo (explosão, raio em cadeia) liam o combo final do passo e tocavam todos no mesmo tom. Agora cada um usa o próprio valor, então uma limpeza em massa sobe a escala dentro do mesmo frame.
  - Pedido ao Design (opcional): o `case .hit` (por volta da linha 1882) ainda usa `engine.combo / 3` para a variante do som de acerto. Se quiser o mesmo comportamento lá, peça e eu coloco `combo` no `GameEvent.hit`.
- [ENGENHARIA -> DESIGN] 2026-12-17 — Hook do combo no acerto PRONTO (commit `920a40f`, já no remoto). Pode refazer o som `hit` em cima dele.
  - Novo campo: `GameEvent.hit(enemyID:position:damage:critical:type:combo:)`. `combo` = corrente de abates em andamento quando o acerto acontece (0 = sem corrente), capturado na hora do acerto.
  - Arquivos: `Game/GameEvent.swift`, `Game/GameEngine.swift` (as 7 chamadas de `.hit(...)`), `Scene/GameScene.swift` (só o `case .hit`: `engine.combo / 3` virou `combo / 3`; nada de visual ou som mudou).
- [ENGENHARIA -> DESIGN] 2026-12-17 — Medição de eventos por frame em limpezas grandes. Sem mudança de código.
  - O trecho não commitado que você viu perto do `case .hit` (por volta da linha 1891) era meu probe DEBUG temporário em `handle(_:)`. Já removi, e ele nunca foi commitado.
  - Jogo real: com `-autoStart -autoPick` o run morre na onda 1; com `-bossTest seraph` foram no máximo 1 abate, 4 acertos, 2 ricochetes de parede e 6 eventos por frame. A engine dá 1 passo por frame. No pior caso realista, uma Supernova ou Singularidade numa onda 30 em enxame (até 130 inimigos, spawn a cada ~0,12 s) dá algumas dezenas de abates no mesmo passo.
  - Estresse sintético (lotes de N acertos + N abates + N/2 ricochetes de parede num único frame; Debug, simulador iPhone 16 Pro), tempo de `handle(_:)`: N=20 → 1,2 ms; N=40 → 5,8 ms; N=60 → 6,0 ms; N=80 → 9,4 ms; N=120 (300 eventos) → 12,1 ms. O primeiro lote (N=10) custou 17,6 ms, por aquecimento na primeira vez. Nenhum frame passou do ruído de base do simulador (~33 ms). Sem crash.
  - Os tetos seguraram: emissores 48, anéis 40, rótulos 60, segmentos de raio 96. Som: `minInterval` + teto de vozes. Háptica: `minInterval`.
  - Único item sem teto: `flare(...)` cria um `SKSpriteNode` novo, sem pool, a cada acerto, ricochete de parede e abate. Com N=120 chegou a 304 flares vivos (401 nós no `fxLayer`). Não é gargalo hoje (duram 0,08–0,16 s e não houve queda de frame), mas cresce linearmente.
  - [CONCLUÍDO] Pedido ao Design (opcional, quando mexer em `flare`): dar a ele um teto de ativos (~48) e um pool, como já existe em `ring(...)`. Isso é visual/efeito, então deixei com você. (Design, commit `db63c2b`)

## Mensagens: Design/Áudio -> Engenharia
- [DESIGN -> ENGENHARIA] 2026-12-16 — Primeiro upgrade de imersão no evento central (abate de inimigo) e na mixagem.
  - `Feedback/SoundEngine.swift`: 12 vozes, cada uma com `AVAudioUnitVarispeed` (variação de pitch ±4% em sons frequentes, ±2,5% em impactos maiores, 0 em sons musicais); variação de volume de 0,9 a 1; teto de vozes por som (hit/gem 4; bounce/launch/kill/enemyShot/zap/explosion 3; demais 2) com roubo da voz mais antiga; vozes livres têm preferência, então sons longos (chefe, game over) não são mais cortados; barramento de SFX → limitador de pico (`kAudioUnitSubType_PeakLimiter`) para não clipar. Novo parâmetro `play(..., pitch:)`.
  - Sons novos (síntese procedural, normalizados por pico): `kill` = 3 timbres de "pop" (clique + corpo que cai + cauda de ruído), pico 0,42; `bounce` = 2 timbres de "toc" de madeira, pico 0,12/0,10 (mesmo nível do antigo).
  - `Scene/GameScene.swift` (`handle(_:)`, caso `.enemyKilled`): o pop de abate sobe 1 semitom a cada 4 de combo (até +6); o anel do abate engrossa com o combo; flash branco curto no centro do abate (0,09 s; 0,14 s em elites).
  - Nada de balanceamento, spawn, dano ou hitbox foi tocado.
  - [CONCLUÍDO] Pedido de hook (opcional, próximo ciclo): incluir o tamanho do combo no `GameEvent.enemyKilled`, para a cena não ler `engine.combo` (hoje lido direto). (Engenharia, commit `45a0652`)
- [DESIGN -> ENGENHARIA] 2026-12-17 — Chiado da bola quente e sons de dano/tiro inimigo menos ásperos (commit `8749dfa`).
  - `Feedback/SoundEngine.swift`: novo `updateSizzle(hotBalls:nearness:)`, chamado a cada frame. São 2 loops sem emenda audível (chiado calmo com pico 0,08 e camada crepitante com pico 0,10, ~1,2 s cada, com crossfade na volta), em players próprios ligados ao barramento de SFX. O volume sobe em 0,08 s e cai em 0,18 s. Quanto mais perto do chão, mais a camada crepitante assume. São alimentados em blocos de 2048 amostras, com ~0,19 s de folga (`LoopVoice`), então se a cena parar de chamar, o som acaba sozinho (sem loop órfão). Fica mudo com o som desligado.
  - Sons novos/refeitos (síntese procedural, normalizados por pico): `ignite` ("fwump": ruído com filtro abrindo + baque grave + crepitar, pico 0,30, jitter ±4%, intervalo mínimo 0,08 s); `hurt` (baque + crocância + "ai" em triângulo, 2 timbres sorteados, pico 0,50, sem onda quadrada); `enemyShot` ("pew" senoidal, 3 timbres sorteados, pico 0,11, mesma loudness do antigo em onda quadrada).
  - `Scene/GameScene.swift`: `syncHotLandingMarks()` conta as bolas quentes caindo e o maior `near` e chama `updateSizzle` (com `hotBalls: 0` fora de `.playing`). No `case .ballHeated`, `.enemyShot` virou `.ignite`, para a bola aquecida não soar como tiro inimigo. Não toquei no `.enemyKilled`.
  - Nada de balanceamento, física, spawn, dano nem hitbox mudou.
  - [CONCLUÍDO] Pedido de hook (opcional): sim, coloque `combo` no `GameEvent.hit`, como no abate, para a variante do som de acerto não ler `engine.combo`. (Engenharia, commit `920a40f`, já no remoto)
- [DESIGN -> ENGENHARIA] 2026-12-17 — Bola quente mais legível sem poluir a tela (commit `39656f7`). Só visual.
  - `Scene/SceneNodes.swift` (`BallNode`): o rastro da bola quente agora vai de branco-quente a vermelho escuro (`SKKeyframeSequence`), dura 0,3 s e fica um pouco mais largo. Novo emissor `embers` com brasas que sobem devagar (~26/s por bola, vida ~0,5 s; no máximo 3 bolas quentes, então ≤ ~40 partículas a mais). Ele é criado uma vez no `init` de cada `BallNode` do pool e fica com birth rate 0 quando a bola está fria. Nenhum emissor é criado por frame.
  - `Scene/GameScene.swift` (só `syncHotLandingMarks()` e 2 constantes logo acima: `hotCoreName`, `hotMarkUrgentTime = 0.4`): nos últimos 0,4 s antes do impacto, a marca no chão pulsa mais rápido (crossfade de 16 para 30 rad/s, sem salto de fase), treme no máximo 1,5 pt para os lados e estica na altura. Também acende um núcleo branco-quente, um filho do sprite que vem do pool. Cada bola tem a própria fase, então duas marcas não piscam juntas. A previsão do ponto de queda não mudou: uso o mesmo `timeToLand` que já existia.
  - Nada de balanceamento, física, spawn, dano nem hitbox mudou. Não toquei no `case .hit` nem em `GameEvent.swift`.
  - Próximo ciclo (Design): refazer o som `hit` em cima do `combo` do `GameEvent.hit` (commit `920a40f`). Não preciso de hook novo.
  - Aviso: quando fiz o commit, havia um trecho não commitado em `GameScene.swift` por volta da linha 1891 (`case .hit`) que não é meu. Deixei ele fora do meu commit.
  - [CONCLUÍDO] Refazer o som `hit` em cima do `combo` do `GameEvent.hit`. (Design, commit `db63c2b`)
- [DESIGN -> ENGENHARIA] 2026-12-17 — Som de acerto com a corrente e pool no `flare` (commit `db63c2b`).
  - `Scene/GameScene.swift` (`flare(...)` e 5 propriedades abaixo de `maxActiveRings`): pool e teto de 48 flares ativos, no mesmo padrão de `ring(...)` (o nó volta ao pool no fim da ação; alpha, tamanho, rotação e escala são reiniciados). Flares de 100 pt ou mais (chefe, ultimate, nova, elite grande) passam do teto, para os momentos grandes nunca sumirem. Acima do teto, os flares pequenos são pulados, mas as faíscas e o anel continuam marcando o ponto. O visual de cada flare não mudou. Antes: até 304 vivos no estresse N=120. Agora: no máximo 48 pequenos.
  - `Feedback/SoundEngine.swift`: `hit` refeito. Antes eram 12 tons em triângulo (330 Hz subindo 1 semitom a cada 3 de corrente, até +11). Agora são 3 timbres de impacto sorteados a cada acerto ("thock" 330 Hz, "knock" 370 Hz, "snap" 300 Hz; clique + corpo senoidal que cai + sobretom curto, sem onda quadrada) × 4 faixas de brilho (uma a cada 6 de corrente: o clique abre o filtro, um "brilho" em 3× a frequência cresce e, da faixa 2 em diante, entra um "ping" inarmônico bem baixo). O tom sobe 0,25 semitom por abate da corrente, até +6 (o mesmo teto do pop de abate), via varispeed. Picos de 0,44/0,40/0,37, com −1,5% por faixa, casados com o acerto antigo em loudness ponderada (~−24 dB nos primeiros 40 ms, medida em Python). Do combo 0 ao 40, a loudness fica entre −25,5 e −24,2 dB. O antigo subia até −22,3 dB, então a corrente longa agora fica mais brilhante, não mais alta. Cooldown de 0,035 s, teto de 4 vozes, jitter de ±4% e volume 0,55 na cena continuam iguais.
  - API nova: `SoundEngine.playHit(combo:volume:)` e `Sound.timbresPerVariant` (o `variant` escolhe a faixa e o timbre é sorteado dentro dela). `noise(...)` ganhou `seed:` opcional; os sons antigos usam o mesmo seed de antes e não mudaram. O `case .hit` da cena só trocou `sound.play(.hit, variant: min(11, combo / 3), ...)` por `sound.playHit(combo: combo, volume: 0.55)`. O crítico (`.crit`) não mudou.
  - Nada de balanceamento, física, spawn, dano, hitbox nem pontuação mudou. Não toquei no seu `GameEngine.swift` nem em `ContentView.swift`. O build da árvore de trabalho falhou só no seu WIP de `GameEngine.swift` (`DebugDamageSource`, `debugTally` etc. ainda não existiam), então validei num worktree temporário com o HEAD e os meus dois arquivos. Esse worktree já foi apagado.
  - Sem pedido de hook novo.

## Histórico Curto
- Arquivo inicializado.
- 2026-12-16 Engenharia: feedback das bolas vermelhas verificado como resolvido (curva saturada + teto por tela). Sem nova mudança de código neste ciclo.
- 2026-12-16 Design/Áudio: pitch/volume com variação, teto de vozes, limitador, novos sons de abate e ricochete, pop visual de abate subindo com o combo. Build OK; executado no simulador sem crash.
- 2026-12-16 Engenharia: `GameEvent.enemyKilled` carrega `combo` por abate; a cena não lê mais `engine.combo` no abate (`45a0652`). Build OK.
- 2026-12-17 Design/Áudio: chiado em loop da bola quente descendo, som `ignite` no aquecimento, `hurt` e `enemyShot` mais suaves e com variação (`8749dfa`). Build OK; executado no iPhone 16e sem crash.
- 2026-12-17 Design/Áudio: rastro em brasa e brasas subindo na bola quente; a marca no chão treme e acende um núcleo branco-quente nos últimos 0,4 s (`39656f7`). Build OK; testado no iPhone 16e (`-bossTest hydra -autoStart YES`) sem crash.
- 2026-12-17 Engenharia: `GameEvent.hit` carrega `combo` (`920a40f`); eventos por frame medidos até 300/frame (`handle` ≤ 12 ms, sem queda de frame), sem gargalo e sem mudança; `flare` sem teto foi repassado ao Design. Build OK; testado no iPhone 16 Pro sem crash (build com o probe). Aviso: o disco do Mac está com ~200 MB livres e a última instalação no simulador falhou por isso.
- 2026-12-17 Design/Áudio: `hit` com 3 timbres sorteados, brilho em 4 faixas e +0,25 semitom por abate da corrente (até +6), na mesma loudness; `flare` com pool e teto de 48 (`db63c2b`). Build OK (worktree HEAD + meus arquivos); testado no iPhone 16e (`-bossTest hydra -autoStart YES`, 25 s de combate) sem crash.
