# GDD — Demo de Rally (nome provisório: **Cascalho**)

> Documento vivo. Versão 0.1 — 29/11/2026
> Engine: **Godot 4.7** · Física: **Jolt** · Linguagem: **GDScript**

---

## 1. Visão geral

**Pitch:** rally arcade em estágios curtos, ponto-a-ponto, contra o relógio. Um carro pequeno e leve, que balança na suspensão, derrapa em cascalho e pula lombadas, num mundo low-poly estilizado e aconchegante.

**Gênero:** corrida arcade / time attack de rally (referência de *gênero e sensação*: rallies indie low-poly; não copiamos pistas, carros, HUD ou identidade visual de nenhum jogo existente).

**Pilares**
1. **O carro é o personagem.** Peso, rolagem da carroceria, mola comprimindo nas lombadas — o jogador tem que *sentir* a suspensão.
2. **Derrapar é gostoso, não punitivo.** Física arcade com cara de simulação: o carro escorrega, mas é controlável com acelerador e volante.
3. **Leitura rápida da pista.** Visual limpo, cores chapadas, placas de curva, nada de poluição visual.
4. **Sessões curtas.** Um estágio de 1–3 min, reset instantâneo, "só mais uma".

---

## 2. Escopo da demo (milestones)

> **Foco atual:** só **dirigir o carro** num cenário aberto, com a física de suspensão e todos os efeitos de câmera. Loop de gameplay (gates, tempo, HUD de corrida) fica para depois.

| Fase | Entrega | Critério de pronto |
|------|---------|--------------------|
| **M0 — Dirigir no mundo aberto** *(agora)* | Terreno aberto com elevações + carro com peças separadas e suspensão por raycast + câmera com todos os efeitos + overlay de debug | Dá pra dirigir livre, pular, derrapar e ver as molas trabalhando; parâmetros ajustáveis no Inspector |
| M1 — Sensação de direção | Tuning de pneu/drift, tipos de superfície (asfalto/cascalho/grama), marcas de pneu e poeira | Drift controlável em cascalho; diferença clara entre superfícies |
| *Depois* — Loop de gameplay | Pista ponto-a-ponto com gates, cronômetro, penalidade, HUD de corrida (seção 3) | — |
| *Depois* — Polish | Modelo final, cenário low-poly, pós-processamento, áudio de motor | — |

**Fora do escopo da demo:** multiplayer, carreira, garagem/upgrades, dano, clima dinâmico, editor de pista.

---

## 3. Loop de jogo (depois — não faz parte do M0)

1. Largada com contagem regressiva.
2. Pista ponto-a-ponto com **gates** numerados (ex.: "Gate 3 de 12"). Passar em todos em ordem.
3. Pular um gate = **+5 s** de penalidade (ou reset forçado — decidir no playtest).
4. Capotou/caiu: botão de **reset** volta ao último gate (custa tempo real, não penalidade).
5. Fim: tempo total + melhor tempo salvo localmente.

**HUD (M2):** cronômetro + gate atual no topo; mini-indicador da próxima curva; velocímetro + marcha no canto; barras de entrada (volante/acelerador/freio) — úteis também para debug.

---

## 4. Física do carro (núcleo do projeto)

### 4.1 A modelagem precisa ser separada? **Sim — mas não é a malha que faz a física.**

A física **não** vem da malha. Ela vem de um corpo rígido (o chassi) + 4 raios (as rodas). As malhas só **mostram** o resultado. Por isso a modelagem precisa ser separada em partes, para cada parte poder se mover sozinha:

| Peça | Obrigatória? | Por que separada | Como se move |
|------|--------------|------------------|--------------|
| **Carroceria** | Sim | Balança (rolagem/arfagem) por cima das rodas | Segue o `RigidBody3D` + uma inclinação extra só visual (molinha visual) para exagerar o efeito |
| **4 rodas** (FL, FR, RL, RR) | Sim | Sobem/descem com a mola, giram, esterçam — cada uma de forma independente | Altura = ponto onde o raio tocou o chão + raio da roda; giro = velocidade / raio; esterço só nas dianteiras |
| Cubo / pinça de freio | Opcional | Esterça junto com a roda, mas **não gira** — fica bonito com a roda girando atrás | Filho do pivô de esterço |
| Volante interno | Opcional | Gira com o esterço (visível pelo vidro traseiro) | Rotação = esterço × relação |
| Portas, capô, para-choques | **Não** | Sem dano na demo — ficam colados na carroceria | — |

**Se as rodas fizessem parte da malha da carroceria**, elas iriam inclinar junto com o chassi, nunca subiriam/desceriam e nunca girariam — o efeito de amortecedor some. É exatamente por isso que a separação é obrigatória.

**Cada roda usa 2 nós** para não misturar rotações (esterço e giro em eixos diferentes):

```
WheelFL (Node3D)            ← ponto de fixação da suspensão, fixo no chassi
└── SteerPivot (Node3D)     ← desce/sobe com a mola (posição Y) e esterça (rotação Y)
    ├── Hub (opcional)      ← pinça/cubo: esterça, não gira
    └── Spin (Node3D)       ← gira no eixo X (rolagem da roda)
        └── WheelMesh
```

**Modelo atual** (`assets/models/rally_car.glb`, fonte em `assets/source/rally_car.blend`): hatch 3 portas original, 75 objetos separados (~19k triângulos).
- `Body` (vazio) → painéis: `Hood`, `Fender_L/R`, `Door_L/R`, `Quarter_L/R`, `FrontPanel`, `RearPanel`, `Greenhouse` (teto/colunas), `Hatch`, vidros `Glass_*`, `Bumper_F/R`, `Grille`, `Headlight_L/R`, `Taillight_L/R`, `Indicator_L/R`, `RallyLamp_L/R`, `Mirror_L/R`, `DoorHandle_L/R`, `SideSkirt_L/R`, `Flare_FL…RR`, `Mudflap_FL…RR`, `Spoiler`, `Plate_F/R`, `Wipers`, `RearWiper`, `Antenna`, `Exhaust`, `FuelCap`, `Cowl`, `Underbody`, `WheelWells`.
- `Wheel_FL…RR` (vazio no centro da roda) → `Tire_*`, `Rim_*`, `Disc_*`: **giram** (vão para o nó `Spin`).
- `Caliper_FL…RR`: pinça de freio, **esterça mas não gira** (vai para o nó `SteerPivot`).
- O `car.gd` encaixa tudo por nome ao iniciar (`_bind_model`) e usa a posição das rodas do modelo para posicionar a suspensão. Trocar o carro = exportar outro `.glb` com os mesmos nomes.

**A física não sabe que as malhas existem.** O chassi tem uma colisão simples (caixa/convexo) e as rodas **não têm colisão** — quem "encosta" no chão são os raios. Isso deixa a física estável e barata, e permite trocar o modelo sem mexer em nada.

**Regras para exportar do Blender (glTF):**
- Origem (pivô) de cada roda **no centro do eixo** da roda.
- Origem da carroceria no centro do chassi, na altura do assoalho.
- Escala real (1 unidade = 1 m). Carro alvo: ~3,8 m × 1,7 m × 1,4 m.
- Nomes fixos: `Body`, `Wheel_FL`, `Wheel_FR`, `Wheel_RL`, `Wheel_RR` (e opcionalmente `Hub_FL`… , `SteeringWheel`).
- **Um único arquivo `.glb`** com os objetos separados dentro — não um arquivo por peça.
- Rodas esquerda e direita podem ser a mesma malha espelhada.
- Rodas com a banda de rodagem centrada no pivô: se a roda "balança" ao girar, o pivô está fora do centro.

No M0 tudo isso é placeholder (caixa + cilindros) com a mesma hierarquia — trocar pelo modelo final depois não muda nenhum código.

### 4.2 Abordagem: suspensão por raycast customizada

Duas opções no Godot:

| | `VehicleBody3D` (nativo) | **RigidBody3D + raycasts (escolhido)** |
|---|---|---|
| Esforço inicial | Baixo | Médio |
| Controle de drift/grip | Limitado, difícil de "arcadear" | Total |
| Previsibilidade com Jolt | Ok | Ótima |
| Ajuste fino da sensação | Poucos parâmetros | Qualquer curva que quisermos |

Escolhemos **raycast customizado** porque o pilar 2 (drift gostoso) depende de controlar o modelo de pneu.

### 4.3 Como funciona (por roda, a cada `_physics_process`)

```
1. Lança um raio (ou ShapeCast esférico) do ponto de fixação da suspensão para baixo.
2. Se tocou o chão:
   compressão = comprimento_repouso - distância
   F_mola     = rigidez * compressão
   F_amort    = amortecimento * velocidade_vertical_da_roda
   F_suspensão = (F_mola - F_amort) ao longo da normal / eixo da mola
3. Pneu — decompõe a velocidade do ponto de contato:
   v_lateral      → força lateral = -v_lateral * grip_lateral * curva_de_grip(slip)
   v_longitudinal → força de tração (motor) ou freio
4. Aplica todas as forças no chassi, NO PONTO de contato (é isso que gera rolagem e arfagem).
5. Atualiza a malha da roda: altura, rotação de giro, ângulo de esterço.
```

**Extras de sensação:**
- **Barra estabilizadora:** transfere força entre rodas do mesmo eixo, controla a rolagem.
- **Freio de mão:** derruba o grip lateral traseiro → inicia o drift.
- **Curva de grip** (`Curve` do Godot): grip alto em slip baixo, cai depois de um pico → derrapagem progressiva.
- **Superfícies:** cada colisor tem um multiplicador de grip (asfalto 1.0, cascalho 0.7, grama 0.5).
- **Controle no ar:** torque leve para nivelar o carro em saltos (ajuda arcade).
- **Centro de massa baixo** (`center_of_mass` manual) para não capotar à toa.
- **Peso no giro:** inércia de yaw alta (`custom_inertia`), traseira com menos grip e pico de deriva menor que a frente → o carro demora a começar a girar e depois carrega o giro.
- **Contra-esterço automático** (`countersteer_assist`): com o volante solto, as rodas da frente apontam para onde o carro vai.
- **Estabilizador de drift** (`drift_hold_angle_deg`, `drift_stability`): acima de ~28° de deriva, um torque puxa o carro de volta → segura drifts de 30–45° no acelerador sem rodar à toa.
- **Poeira e marcas** (`TireEffects` + `SkidMarks`): saem pela intensidade de arrasto de cada pneu (`skid`) em chão solto (`loose`).
- **Molinha visual da carroceria:** o nó `Body` recebe uma rotação extra calculada pela aceleração do carro (lateral → rolagem, longitudinal → arfagem), passada por uma mola amortecida. Não afeta a física — só exagera o balanço para ficar mais "cartoon" e legível. Intensidade ajustável (0 = só física real).
- **Motor:** curva de torque por RPM + caixa automática de 5 marchas (manual opcional depois).

### 4.4 Parâmetros iniciais (expostos com `@export`)

| Parâmetro | Valor inicial |
|-----------|---------------|
| Massa | 1100 kg |
| Comprimento da suspensão | 0,45 m |
| Rigidez da mola | ~ 35 000 N/m por roda |
| Amortecimento | ~ 3 000 N·s/m |
| Raio da roda | 0,33 m |
| Esterço máximo | 30° (reduz com a velocidade) |
| Grip lateral dianteiro / traseiro | 1,0 / 0,9 |
| Grip traseiro com freio de mão | 0,35 |
| Tração | Integral (AWD), 40% frente / 60% trás |

Valores são ponto de partida — a ideia do M0 é justamente ajustar isso dirigindo.

### 4.5 Hierarquia de cena do carro

```
Car (RigidBody3D)                  ← script car.gd
├── CollisionShape3D               ← caixa/convexo simples do chassi (nunca a malha detalhada)
├── Visual (Node3D)
│   └── Body (MeshInstance3D)      ← carroceria; pode receber tilt visual extra
├── Wheels (Node3D)
│   ├── WheelFL (Node3D)           ← script wheel.gd: raycast + forças
│   │   ├── RayCast3D / ShapeCast3D
│   │   └── SteerPivot → Spin → WheelMesh   (ver 4.1)
│   ├── WheelFR …
│   ├── WheelRL …
│   └── WheelRR …
├── CameraTarget (Node3D)
└── Effects (Node3D)               ← poeira, marcas de pneu (M1)
```

---

## 5. Câmera

A câmera faz metade da sensação de velocidade e peso. Todos os efeitos com intensidade ajustável e possíveis de desligar.

| Efeito | Como funciona |
|--------|---------------|
| **Perseguição com atraso** | Alvo atrás e acima do carro; posição segue com mola amortecida (não lerp fixo) → o carro "escapa" um pouco ao acelerar e a câmera alcança ao frear |
| **Olhar para a velocidade** | Direção da câmera = mistura entre a frente do carro e o vetor de velocidade → no drift você vê a curva, não a lateral do carro |
| **Altura ignora a suspensão** | Câmera segue a altura suavizada do carro, não a do chassi → as lombadas aparecem *no carro*, não na tela inteira |
| **FOV dinâmico** | 70° parado → ~85° em alta velocidade |
| **Tremor (trauma)** | Pouso de salto e batida somam "trauma"; tremor = trauma² com ruído, decai rápido |
| **Vibração de superfície** | Tremor bem leve contínuo proporcional à velocidade em cascalho/grama |
| **Inclinação no drift** | Leve roll da câmera (2–4°) para o lado da derrapagem |
| **Afasta em velocidade** | Distância aumenta um pouco com a velocidade |
| **Olhar para trás / livre** | Segurar botão → olha para trás; analógico direito → orbita, volta sozinho após 1–2 s |
| **Colisão da câmera** | `SpringArm3D` para não atravessar morros |

Câmeras alternativas: **perseguição perto**, **perseguição longe**, **capô** (tecla C).

---

## 6. Controles

| Ação | Teclado | Gamepad |
|------|---------|---------|
| Acelerar | W / ↑ | RT |
| Frear / ré | S / ↓ | LT |
| Esterçar | A D / ← → | Analógico esquerdo |
| Freio de mão | Espaço | A / Cruz |
| Reset | R | Y / Triângulo |
| Trocar câmera | C | RB |
| Olhar para trás | Q | LB |
| Orbitar câmera | Mouse | Analógico direito |
| Debug overlay | F1 | — |

Entrada analógica com suavização no teclado (volante não pula de 0 para 1 instantaneamente).

---

## 7. Direção de arte

### 7.1 É cel shading? **Não exatamente.**

O visual de referência é **low-poly estilizado com iluminação suave**, não cel shading clássico:
- **Não tem** contorno preto nem bandas duras de luz e sombra (marcas do cel shading).
- **Tem** cores chapadas por face (flat shading), sombras suaves, céu em degradê, névoa de distância forte, bloom no sol e um leve aspecto "pintado" nas texturas do chão e da grama.

Se quisermos um toque de toon, dá pra usar uma **rampa de luz suave** (2–3 tons com transição macia) no shader, sem contorno. Vamos testar as duas versões no M3.

### 7.2 Receita técnica

- **Renderer: Forward+** *(feito)*. *GL Compatibility* não tem SSAO, SDFGI nem névoa volumétrica.
- **Materiais do cenário sem especular** (`metallic_specular = 0`): chão plano visto de lado reflete o céu e fica azulado.
- **Cores:** textura de paleta pequena (ex.: 32×32) — cada face aponta para uma cor. Um material só para quase tudo.
- **WorldEnvironment:** céu procedural em degradê, névoa de profundidade, glow/bloom, SSAO suave, tonemap AgX ou Filmic.
- **Luz:** 1 `DirectionalLight3D` com sombra suave; horários diferentes (manhã, pôr do sol, noite) só trocando ambiente + luz.
- **Chão:** textura com ruído pintado + marcas de pneu (decals ou trail mesh) no M1.
- **Vegetação:** pinheiros e árvores low-poly, grama em `MultiMeshInstance3D`.

### 7.3 Paleta inicial

Grama verde-oliva, estrada bege-areia, cerca marrom-madeira, céu azul-claro → horizonte quase branco; carro com cor saturada para se destacar do cenário.

---

## 8. M0 — Mundo aberto para dirigir (detalhado)

**Objetivo:** um mundo aberto livre, sem objetivo, para dirigir e ajustar a suspensão e a câmera. Os obstáculos abaixo ficam espalhados pelo mapa para ir testar quando quiser. Sem gráfico bonito, só cores chapadas.

### 8.1 Terreno
- Área ~ **300 × 300 m**, gerada por script a partir de ruído (`FastNoiseLite`), com colinas suaves.
- Colisão: `HeightMapShape3D` (rápido e estável com Jolt).
- Material com xadrez/grade para dar noção de velocidade.

### 8.2 Estações de teste (obstáculos posicionados no terreno)

| Estação | O que testa |
|---------|-------------|
| **Pista plana / skidpad** (círculo de 40 m) | Grip, drift em regime constante, freio de mão |
| **Lombadas em sequência** (costelas tipo "costeleta") | Amortecimento: o carro não pode quicar descontrolado |
| **Rampa de salto** + área de pouso | Pouso, controle no ar, mola no fim do curso |
| **Curva inclinada** (banked) | Transferência de carga e rolagem |
| **Morro íngreme** subida/descida | Tração, motor, freio em declive |
| **Lombada isolada só de um lado** | Rolagem assimétrica, barra estabilizadora |
| **Degrau / meio-fio** (10–20 cm) | Raycast vs ShapeCast, roda não pode "atravessar" quina |

### 8.3 Overlay de debug (F1)
- Velocidade (km/h), RPM, marcha.
- Por roda: compressão da mola (barra), em contato ou não, slip lateral.
- Linhas no mundo: raio de cada suspensão e vetor de força em cada roda.
- Ajuste de parâmetros ao vivo pelo Inspector com o jogo rodando.

### 8.4 Como rodar e testar
- Cena principal: `res://scenes/main.tscn` (F5 no editor).
- Mapa das estações (o carro nasce em 0,0 olhando para o norte/-Z): **norte** lombadas · **leste** skidpad · **oeste** salto "mesa" · **sudoeste** curva inclinada · **nordeste** degraus e lombadas de um lado · **sudeste** morro íngreme.
- **Circuito de cascalho** (~1 km, spline fechada em `ROAD_CONTROL` no `terrain.gd`) passando pelo spawn e pelas lombadas, com sulcos de pneu, muretas de pedra, cercas de madeira (com colisão) e placas de curva no lado de fora das curvas fechadas.
- **Cenário** (`world_decor.gd`): pinheiros, árvores de copa, arbustos e pedras em MultiMesh com flat shading, agrupados em bosques; grama em blocos com vento (`shaders/grass.gdshader`) visível até ~95 m; céu com nuvens (`shaders/sky.gdshader`).
- **Superfície:** as rodas perguntam ao terreno (`surface_at`) se estão em cascalho (grip 0.85, poeira) ou grama (grip 0.74, pouca poeira).
- Teste automático sem jogar (imprime posição, velocidade, marcha, compressão das molas, deriva e FPS):
  `godot --headless --path . -- --autotest=drive` (também `jump`, `bumps`, `bank`, `drift`, `road` — este segue a estrada sozinho).
- Gravar vídeo para revisão: `godot --path . --write-movie out.avi --fixed-fps 30 -- --autotest=road`.

### 8.5 Critérios de pronto do M0
- [ ] Carro parado assenta nas molas sem tremer.
- [ ] Nas lombadas a carroceria balança e estabiliza em 1–2 oscilações.
- [ ] Rolagem visível na curva; arfagem visível ao frear/acelerar.
- [ ] Freio de mão inicia um drift que dá para segurar com o acelerador.
- [ ] Salto da rampa pousa sem quicar absurdamente nem atravessar o chão.
- [ ] Reset (R) recoloca o carro em pé.

---

## 9. Estrutura de pastas

```
res://
├── docs/            GDD e notas
├── scenes/
│   ├── test/        physics_lab.tscn (M0)
│   ├── car/         car.tscn
│   └── stages/      (M2)
├── scripts/
│   ├── car/         car.gd, wheel.gd, engine.gd
│   ├── camera/      chase_camera.gd
│   ├── world/       terrain_generator.gd
│   └── debug/       debug_overlay.gd
├── assets/
│   ├── models/      carro e cenário (.glb)
│   ├── materials/
│   └── textures/    paleta
└── resources/       CarSettings (.tres) — tuning salvo por carro
```

---

## 10. Riscos e questões em aberto

- **Sensação de drift** é o maior risco — por isso o M0/M1 inteiro é sobre isso.
- **Raycast vs ShapeCast** nas rodas: raycast é mais barato mas "cai" em quinas; testar ShapeCast esférico na estação do degrau.
- **Taxa de física:** começar em 60 Hz; se as molas ficarem instáveis, subir para 120 Hz.
- **Penalidade de gate:** tempo extra ou reset forçado? Decidir no playtest do M2.
- **Nome do jogo** e identidade visual própria do carro (fictício, sem marca real).
