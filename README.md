# Car Simulator

Demo de direção de rally em **Godot 4.7**: um carro com física de suspensão de verdade num mundo aberto de cascalho, grama e colinas. Por enquanto não há loop de jogo, a ideia é só dirigir e sentir o carro: peso, rolagem da carroceria, drift, poeira e marcas de pneu.

![Carro na estrada de cascalho](docs/screenshots/hero.jpg)

<p align="center">
  <img src="docs/screenshots/drift.gif" alt="Drift com poeira e marcas de pneu" width="600">
</p>

| | |
|---|---|
| ![Drift no cascalho](docs/screenshots/drift.jpg) | ![Saindo de lado para a grama](docs/screenshots/drift-grama.jpg) |
| ![Salto na rampa](docs/screenshots/salto.jpg) | ![Circuito com cercas e colinas](docs/screenshots/cenario.jpg) |

## O que tem

**Física do carro** (`scripts/car/`)
- `RigidBody3D` com suspensão por raycast em cada roda: mola, amortecedor separado para compressão e retorno, e batente.
- Modelo de pneu com curva de escorregamento lateral, círculo de atrito e aderência por tipo de chão (cascalho, grama, superfícies duras).
- Barras estabilizadoras, arrasto e downforce, centro de massa e inércia ajustados.
- Tração integral, câmbio automático de 5 marchas e ré, freio de mão.
- Contraesterço assistido e estabilizador de drift: o carro gira e escorrega em velocidade, mas dá para segurar a derrapagem.
- Carroceria com mola visual própria (rolagem e arfagem exageradas só no visual).

**Carro modelado em peças separadas** (`assets/models/rally_car.glb`, fonte em `assets/source/rally_car.blend`)
- Hatch de rally original com 75 objetos: portas, capô, para-lamas, vidros, para-choques, faróis, faróis de milha, apara-barro, aerofólio etc.
- Rodas (pneu, roda, disco) e pinças são peças à parte: as rodas giram, esterçam e sobem e descem com a suspensão.

**Efeitos**
- Poeira contínua por roda, mais forte no cascalho e quando o carro derrapa.
- Marcas de pneu que ficam no chão.
- Câmera de perseguição com mola, FOV pela velocidade, tremor em impactos, inclinação no drift, olhar para trás e órbita com o mouse. Tem três modos: perto, longe e capô.

**Mundo procedural** (`scripts/world/`)
- Terreno de ~400 × 400 m com colinas, gerado por ruído.
- Circuito de cascalho fechado com sulcos de pneu, muretas de pedra, cercas de madeira e placas de curva.
- Pinheiros, árvores, arbustos, pedras e grama com vento.
- Áreas de teste: costelas (washboard), rampa de salto, curva inclinada, lombadas e uma área aberta para drift.
- Céu com nuvens, névoa e iluminação com sombras.

## Controles

| Ação | Teclado | Controle |
|---|---|---|
| Acelerar / Frear e ré | W / S (ou setas) | RT / LT |
| Esterçar | A / D (ou setas) | Analógico esquerdo |
| Freio de mão | Espaço | A |
| Resetar o carro | R | Y |
| Trocar câmera | C | RB |
| Olhar para trás | Q | LB |
| Orbitar câmera | Botão direito + mouse | Analógico direito |
| Telemetria (debug) | F1 | Back |
| Tela cheia | F11 | |

## Como rodar

1. Instale o [Godot 4.7](https://godotengine.org/) (versão padrão, sem .NET).
2. Abra o `project.godot` no editor e aperte **F5**.

### Testes automáticos

Dá para rodar um piloto automático e ver a telemetria no console:

```powershell
godot --path . -- --autotest=road
```

Modos: `drive`, `drift`, `jump`, `bumps`, `bank` e `road` (segue o circuito). Para gravar vídeo sem o painel de debug:

```powershell
godot --path . --write-movie gravacao.avi --fixed-fps 30 -- --autotest=road --clean --orbit=140
```

`--orbit=<graus>` trava a câmera num ângulo em volta do carro.

## Estrutura

```
assets/      modelo do carro (.glb) e fonte do Blender
docs/        GDD e prints
scenes/      main.tscn e car/car.tscn
scripts/     car/ (física, rodas, efeitos), camera/, world/ (terreno, decoração), debug/
shaders/     céu e grama
addons/      plugin godot_ai (ponte MCP com o editor, só para desenvolvimento)
```

O documento de design completo está em [docs/GDD.md](docs/GDD.md).

## Licença

[MIT](LICENSE). O plugin em `addons/godot_ai` tem a sua própria licença MIT, em [addons/godot_ai/LICENSE](addons/godot_ai/LICENSE).
