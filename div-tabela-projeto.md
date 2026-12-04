# Plano de Divisão de Tarefas — Projeto de Sistemas Operativos (2ª Parte)

Este plano organiza o desenvolvimento da 2ª parte do projeto (**CloudIST**) para dois estudantes, permitindo o trabalho em paralelo através de camadas verticais e garantindo que ambos dominam toda a arquitetura para a avaliação oral.

---

## Fase 0: Contrato Comum (30 minutos em conjunto)
Antes de iniciar o desenvolvimento em paralelo, ambos devem acordar e criar um ficheiro de cabeçalho comum (ex: `protocol.h`) contendo:
* **Constantes do Protocolo:** Valores dos `OP_CODE` (`1` a `6`) e tamanhos fixos das strings (`40` bytes para IDs e caminhos de FIFOs; `1024` bytes para caminhos de ficheiros).
* **Funções Auxiliares de I/O:** Assinaturas para leitura e escrita garantida de N bytes (`read_all` e `write_all`).
* **Formato das Mensagens:** Estrutura exata dos pedidos e respostas, incluindo desde logo o envio do `pid_t` do cliente na mensagem de `connect` (`OP_CODE = 1`) para suportar o Exercício 2.
* **Regras de Limpeza de Sessão:** Definição clara de como o servidor liberta recursos quando um cliente termina ou fecha o pipe abruptamente.

---

## Tabela de Divisão em Paralelo

| Fase | Estudante A (Tu) | Estudante B (Colega) | Independência e Paralelismo |
| :--- | :--- | :--- | :--- |
| **1. Base do Ex. 1**<br>*(Arranque)* | **API do Cliente + Parsing**<br>• Implementar `cloudIst_connect`, `cloudIst_disconnect`, `cloudIst_define`, `cloudIst_reserve`, `cloudIst_run` e `cloudIst_list_vms`.<br>• Adaptar o comando `E` (esperar) para ser executado localmente no cliente.<br>• Ignorar `SIGPIPE` (`SIG_IGN`) e garantir saída limpa no comando `Q` ou no fim do ficheiro de input. | **Servidor: Tarefa Anfitriã + Buffer PC**<br>• Alterar o `main` do `CloudIST` para aceitar `<max_clients>` e `<FIFO_registo>`.<br>• Criar o FIFO de registo e inicializar o *pool* de `max_clients` tarefas trabalhadoras.<br>• Implementar o buffer produtor-consumidor com `pthread_mutex_t` e `pthread_cond_t` (bloqueando quando atingir `max_clients` sessões ativas). | O cliente escreve no FIFO de registo e a tarefa anfitriã lê desse FIFO para o buffer. Podem ser testados isoladamente antes da integração total. |
| **2. Sessões e VMs**<br>*(Integração)* | **Gestão de Timeout e Sinais (Ex. 2 — Servidor & Cliente)**<br>• Adicionar o parâmetro `<TIMEOUT>` ao comando `R` e à mensagem `OP_CODE = 4`.<br>• Implementar no servidor a monitorização do tempo de execução das VMs: enviar `SIGTERM`, aguardar 2 segundos, enviar `SIGKILL` caso continuem ativas e notificar o cliente com `SIGUSR1`.<br>• Implementar o *signal handler* de `SIGUSR1` no cliente (escrever no `stderr` usando apenas funções *async-signal-safe* e desconectar). | **Tarefas Trabalhadoras + Sincronização Interna (Ex. 1)**<br>• Implementar o ciclo de cada tarefa trabalhadora: extrair pedido do buffer, abrir `req_pipe` e `resp_pipe`, responder ao `connect` e processar os pedidos (`OP_CODE` 2 a 6).<br>• Atualizar o comando `list_vms` para listar todas as VMs alocadas (em execução ou não).<br>• Garantir que a desconexão (ou EOF/crash do cliente) limpa a sessão e reservas pendentes sem interromper VMs em execução. | Enquanto o Estudante B implementa o atendimento das sessões e a sincronização das estruturas internas do servidor, o Estudante A desenvolve a temporização e o tratamento de sinais sobre as reservas. |

---

## Boas Práticas para a Oral e Testes Finais

1. **Code Review Cruzado:** Antes de integrar qualquer funcionalidade na branch principal, o colega que não escreveu o código deve revê-lo e validá-lo:
   * *Estudante B explica:* Sincronização do buffer produtor-consumidor (`pthread_cond_wait` / `pthread_cond_signal`) e controlo do limite `max_clients`.
   * *Estudante A explica:* Ordem espelhada de abertura dos FIFOs, serialização binária e segurança do *signal handler* (`SIGUSR1`).
2. **Testes Conjuntos de Stress:** Criar e executar em conjunto cenários de teste com múltiplos clientes concorrentes:
   * Lançar mais clientes do que `<max_clients>` em simultâneo para validar o bloqueio e desbloqueio da tarefa anfitriã.
   * Terminar um cliente abruptamente (`kill -9`) a meio de uma sessão para validar a deteção de EOF e a limpeza de reservas inativas.
   * Executar uma reserva com `<TIMEOUT>` reduzido num programa bloqueado para validar a sequência `SIGTERM` $\rightarrow$ 2s $\rightarrow$ `SIGKILL` $\rightarrow$ `SIGUSR1`.