# Suite de Testes — CloudIST (Parte 2)

Testes automatizados baseados no enunciado da 2.ª parte e no guião oficial [`tecnico-so/test-guide_cloudist_part-2`](https://github.com/tecnico-so/test-guide_cloudist_part-2).

## Scripts Disponíveis

| Script | Descrição |
| :--- | :--- |
| `tests/suite_50.sh` | **Suite principal unificada** (66 testes do Exercício 1 + 10 testes do Exercício 2 = **76 testes**), com saída colorida, casos do guião oficial, fronteiras, concorrência, caos e auditoria de FD leaks/zombies. |
| `tests/run_tests.sh` | Testes funcionais rápidos de fumo (6 cenários base). |
| `tests/stress_clients.sh` | Stress configurável (`./tests/stress_clients.sh [num_clientes] [max_clients] [servidores]`). |

---

## Como Correr a Suite Principal (`tests/suite_50.sh`)

```bash
# Todos os 76 testes (Exercício 1 + Exercício 2: SIGUSR1 e Timeouts — modo por defeito)
./tests/suite_50.sh

# Apenas os 66 testes do Exercício 1 (T01..T50 e T57..T72)
./tests/suite_50.sh --ex1

# Apenas os testes centrais do Guião Oficial (T19, T20, T21, T39, T51..T56)
./tests/suite_50.sh --guide

# Usar exatamente E 15000 (15s) no T39, igual ao passo 2.1 do guião oficial
./tests/suite_50.sh --exact-wait

# Correr apenas um teste específico (ex.: T40)
./tests/suite_50.sh --only T40

# Parar imediatamente na primeira falha
./tests/suite_50.sh --fail-fast

# Desativar / forçar cores ANSI
./tests/suite_50.sh --no-color
./tests/suite_50.sh --color
```

---

## Organização dos 76 Testes

* **Grupo A (`T01`–`T08`) — Argumentos e Limites de Arranque:** validação de `argc`, valores inválidos (`0`/negativos), `.conf` inválido, servidor inexistente sem FIFOs órfãos, path de FIFO no limite exato (`39` vs `40` chars).
* **Grupo B (`T09`–`T18`) — `CONNECT` e `DEFINE`:** specs com CPU fracionário (`2.50`), limpeza de FIFOs *stale*, paths inexistentes ou trocados (ficheiro vs diretoria), duplicados, caminhos relativos, IDs de `39` chars, fronteira `MAX_VM_TYPES = 128` (`129.º` falha).
* **Grupo C (`T19`–`T29`) — `RESERVE`:** fronteiras de RAM, Disk e CPU fracionário, `amount = 0`, `server_id` inválido, tipo desconhecido, soma de múltiplos itens no mesmo servidor, 4 servidores numa linha `R`, rollback atómico, máximo 1 reserva por sessão, limites `MAX_RESERVATIONS_ITEMS = 32` e `MAX_RESERVATION_VMS = 128`.
* **Grupo D (`T30`–`T37`) — `RUN (A)`, Isolamento e `LIST (L)`:** resiliência do pipe após erros em `A`, isolamento de diretórios aninhados entre VMs, recolha de VM com `exit 42`, `LIST` vazio e cruzado (`RESERVED` + `RUNNING`), `DISCONNECT` limpo, comentários/`H`/`E 0`/EOF, reutilização de `reservation_id`.
* **Grupo E (`T38`–`T45`) — Concorrência, Pool `max_clients`, Races e Falhas:** `max_clients = 1`, Guião §2 (`max_clients = 2`), corrida de `DEFINE` com 8 clientes (exatamente 1 vence), contenção de RAM entre 6 clientes, `kill -9` e `kill -TERM` em `PENDING`, `kill -9` em `RUNNING` (VM sobrevive), limpeza seletiva no mesmo `client_id`.
* **Grupo F (`T46`–`T50`) — Stress, Caos e Integridade:** 25 ligações/desligações rápidas, tempestade de 50 `LIST` concorrentes, caos com 10 clientes (4 mortos com `kill -9`), stress de 30 clientes concorrentes (`max_clients = 5`), auditoria de **0 FD leaks** (`/proc/$pid/fd`) e **0 zombies**.
* **Grupo H (`T57`–`T72`) — Cenários Adicionais Estilo Guião Oficial:** fronteira dupla RAM+Disk, CPU decimal exata (`0.125`), isolamento entre servidores, variantes do Guião §2 (`D+R+L` durante espera, saída antecipada do Cliente 11, 2 clientes em espera admitidos 1 a 1), recuperação multi-servidor após `Q`/`kill -9`, ciclo observável `RESERVED → RUNNING → vazio`, partilha de `VMType`s em cascata, reinício do servidor no mesmo FIFO, `E` longo sem bloquear outros clientes, 20 VMs concorrentes, `.conf` só com comentários, limpeza recursiva de outputs criados pela VM, e reserva falhada sem gastar o limite da sessão.
* **Grupo G (`T51`–`T56`, `T73`–`T76` — `--ex2`) — Exercício 2 (`SIGUSR1` e Timeouts):** `SIGUSR1` em `PENDING` e durante `E 15000`, timeout real (`SIGTERM` e `SIGTERM → 2s → SIGKILL`), VM que termina antes do timeout, isolamento de `SIGUSR1` entre clientes, `SIGUSR1` com VM `RUNNING`, timeout em reserva multi-VM, timeouts diferentes em paralelo (`2s` vs `6s`) e recuperação total de RAM após timeout.

---

## Execução Manual em 3 Terminais (Teste 2 do Guião Oficial)

O ficheiro `tests/confs/espera.conf` contém `E 15000`, pronto para reproduzir manualmente a secção 2 do guião:

```bash
# Terminal servidor
./cloudIst/cloudIST 1 4 10 4 4 2 /tmp/reg.fifo

# Terminal cliente 11
./client/client 11 /tmp/p11 /tmp/s11 /tmp/reg.fifo

# Terminal cliente 12
./client/client 12 /tmp/p12 /tmp/s12 /tmp/reg.fifo tests/confs/espera.conf

# Terminal cliente 13
./client/client 13 /tmp/p13 /tmp/s13 /tmp/reg.fifo
```

> **Nota sobre `cpulimit` e comando `R`:** Conforme o FAQ oficial da 2.ª entrega, as VMs são lançadas diretamente via `execl()` (sem `cpulimit`) e o comando `R` usa o formato `R <ID_RESERVA> <TIMEOUT> [<TIPO_VM> <QTD> <ID_SERVIDOR>]+`.
