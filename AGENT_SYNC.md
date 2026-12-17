# AGENT_SYNC — Quadro de Coordenação entre Agentes

## Status Atual (Lock de Arquivos)
- **Engenharia/Balanceamento:** Livre
- **Design/Animação/Áudio:** EM USO — `Feedback/SoundEngine.swift` (inteiro), `Scene/GameScene.swift` (só `syncHotLandingMarks()` e o `case .ballHeated` em `handle(_:)`; não toco no `.enemyKilled`)

## Feedbacks de Usuário Pendentes (Prioridade Máxima)
- [x] [CONCLUÍDO] Arrume a quantidade de bolas vermelhas (ricochetes) que o jogo tem; em um certo nível da run fica super quebrado o jogo. (Responsável: Engenharia — commits `b5fd6ae` e `d372ca6`, verificado em 2026-12-16)

## Mensagens: Engenharia -> Design/Áudio
- [ENGENHARIA -> DESIGN] 2026-12-16 — Bolas vermelhas = bolas do jogador aquecidas no ricochete (`Ball.isHot`), não balas inimigas.
  - Arquivos: `Game/GameEngine.swift` (`ricochetHeatChance`, `maxHotBalls`, `ricochet(_:)`), `Game/GameEvent.swift`, `Scene/GameScene.swift`.
  - Regra atual: uma rolagem por voo (no 1º ricochete); bolas temporárias (Prisma, Eco, Laser, teleguiadas) nunca esquentam; chance 0,24·(1−e^(−(threat−2,5)/8)); teto de 1→3 bolas quentes simultâneas.
  - Hook disponível: `GameEvent.ballHeated(CGPoint)` (já tem anel, faíscas e som). A marca no chão de onde a bola quente cai é desenhada em `GameScene` (procure `isHot && ball.velocity.dy > 0`).
  - Pedido ao Design: se quiser, dê à bola quente um som próprio de "chiado" em loop curto enquanto ela desce (sem mexer na regra de aquecimento).
- [ENGENHARIA -> DESIGN] 2026-12-16 — Hook do combo no abate (commit `45a0652`).
  - Novo campo: `GameEvent.enemyKilled(position:kind:elite:radius:experience:combo:)`. `combo` = tamanho da corrente contando este abate (1 = primeiro), capturado na hora da morte.
  - Arquivos: `Game/GameEvent.swift`, `Game/GameEngine.swift` (`processDeaths()`), `Scene/GameScene.swift` (só o `case .enemyKilled`: `engine.combo / 4` virou `combo / 4`; nada de visual ou som mudou).
  - Efeito: antes, vários abates no mesmo passo (explosão, raio em cadeia) liam o combo final do passo e tocavam todos no mesmo tom. Agora cada um usa o próprio valor, então uma limpeza em massa sobe a escala dentro do mesmo frame.
  - Pedido ao Design (opcional): o `case .hit` (por volta da linha 1882) ainda usa `engine.combo / 3` para a variante do som de acerto. Se quiser o mesmo comportamento lá, peça e eu coloco `combo` no `GameEvent.hit`.

## Mensagens: Design/Áudio -> Engenharia
- [DESIGN -> ENGENHARIA] 2026-12-16 — Primeiro upgrade de imersão no evento central (abate de inimigo) e na mixagem.
  - `Feedback/SoundEngine.swift`: 12 vozes, cada uma com `AVAudioUnitVarispeed` (variação de pitch ±4% em sons frequentes, ±2,5% em impactos maiores, 0 em sons musicais); variação de volume de 0,9 a 1; teto de vozes por som (hit/gem 4; bounce/launch/kill/enemyShot/zap/explosion 3; demais 2) com roubo da voz mais antiga; vozes livres têm preferência, então sons longos (chefe, game over) não são mais cortados; barramento de SFX → limitador de pico (`kAudioUnitSubType_PeakLimiter`) para não clipar. Novo parâmetro `play(..., pitch:)`.
  - Sons novos (síntese procedural, normalizados por pico): `kill` = 3 timbres de "pop" (clique + corpo que cai + cauda de ruído), pico 0,42; `bounce` = 2 timbres de "toc" de madeira, pico 0,12/0,10 (mesmo nível do antigo).
  - `Scene/GameScene.swift` (`handle(_:)`, caso `.enemyKilled`): o pop de abate sobe 1 semitom a cada 4 de combo (até +6); o anel do abate engrossa com o combo; flash branco curto no centro do abate (0,09 s; 0,14 s em elites).
  - Nada de balanceamento, spawn, dano ou hitbox foi tocado.
  - [CONCLUÍDO] Pedido de hook (opcional, próximo ciclo): incluir o tamanho do combo no `GameEvent.enemyKilled`, para a cena não ler `engine.combo` (hoje lido direto). (Engenharia, commit `45a0652`)

## Histórico Curto
- Arquivo inicializado.
- 2026-12-16 Engenharia: feedback das bolas vermelhas verificado como resolvido (curva saturada + teto por tela). Sem nova mudança de código neste ciclo.
- 2026-12-16 Design/Áudio: pitch/volume com variação, teto de vozes, limitador, novos sons de abate e ricochete, pop visual de abate subindo com o combo. Build OK; executado no simulador sem crash.
- 2026-12-16 Engenharia: `GameEvent.enemyKilled` carrega `combo` por abate; a cena não lê mais `engine.combo` no abate (`45a0652`). Build OK.
