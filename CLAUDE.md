# Rebastion — instruções para agentes

Jogo iOS (SwiftUI + SpriteKit) em `Rebastion/`. Lógica em `Game/`, cena e efeitos em `Scene/`, som e vibração em `Feedback/`, telas em `UI/`.

## Dois agentes em loop paralelo

- **`AGENT_SYNC.md`** (raiz) é o canal obrigatório de comunicação e de lock de arquivos entre os loops. Leia antes de editar qualquer arquivo; marque o lock ao começar e libere ao terminar; registre o ciclo no fim.
- **`.claude/agents/game-engenharia.md`**: física, lógica, balanceamento, spawn, performance, eventos. Prioridade máxima a feedback real de usuário.
- **`.claude/agents/game-design-audio.md`**: animações, fluidez, design visual, geração/mixagem de áudio e imersão. Não altera balanceamento, spawn, dano nem hitboxes.

Feedback real de jogador vem sempre antes de qualquer refatoração ou ideia nova.

**Nada rodando depois do ciclo:** nenhum agente pode deixar simuladores ligados ou builds do Rebastion rodando em segundo plano. Ao fim de cada ciclo, encerre o app, os processos de piloto/`xcodebuild`/`xctrace` e desligue os simuladores usados; confira com `xcrun simctl list devices booted`. A sessão principal também confere isso ao fechar cada ciclo.

## Loop contínuo (`/loop`)

- A sessão principal só orquestra: cada ciclo roda os dois subagentes (`game-engenharia` e `game-design-audio`) em paralelo, e cada um respeita o lock do `AGENT_SYNC.md`. O trabalho pesado fica no contexto dos subagentes, não no principal.
- **Contexto em 40%:** ao chegar a 40% do contexto, a sessão principal deve ser limpa (`/clear`) e o loop reiniciado com a mesma instrução. Tudo o que importa já está no `AGENT_SYNC.md`, nos commits e na memória, então nada se perde.
- **Limite de tokens:** quando acabar, parar. Quando o limite resetar, reiniciar o loop **sempre**, a partir do estado do `AGENT_SYNC.md`.
