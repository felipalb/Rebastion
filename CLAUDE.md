# Rebastion — instruções para agentes

Jogo iOS (SwiftUI + SpriteKit) em `Rebastion/`. Lógica em `Game/`, cena e efeitos em `Scene/`, som e vibração em `Feedback/`, telas em `UI/`.

## Dois agentes em loop paralelo

- **`AGENT_SYNC.md`** (raiz) é o canal obrigatório de comunicação e de lock de arquivos entre os loops. Leia antes de editar qualquer arquivo; marque o lock ao começar e libere ao terminar; registre o ciclo no fim.
- **`.claude/agents/game-engenharia.md`**: física, lógica, balanceamento, spawn, performance, eventos. Prioridade máxima a feedback real de usuário.
- **`.claude/agents/game-design-audio.md`**: animações, fluidez, design visual, geração/mixagem de áudio e imersão. Não altera balanceamento, spawn, dano nem hitboxes.

Feedback real de jogador vem sempre antes de qualquer refatoração ou ideia nova.
