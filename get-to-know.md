## Named Pipes
--------------
# Why named pipes?
- Vamos usar aqui named pipes, dado as suas diferenças com pipes: permitem a relação entre quaisquer processos
  independentes, e não apenas entre fork() com pai e filho. Eles possuem uma entrada lógica no sistema de ficheiros
  sendo recursos temporários;
- Criados com: int mkfifo(const char *pathname, mode_t mode); Seguidos de open();
- A entrada no diretório persiste até ser removida explicitamente com unlink().

Em conclusão, named pipes permitem a integração entre servidor e cliente muito mais acessível, persistente em longo
percurso e funciona até ser removida.

# Create named pipes:
Bibliotecas necessárias: *<sys/types.h>, <sys/stat.h>, <fcntl.h> e <unistd.h>*.
*pathname: caminho onde criar o FIFO, no projeto corresponde ao /tmp/CloudIST
mode_t mode: 0666 ou 0777: A diferença entre eles basicamente é que 0777 adiciona permissão de execução, algo que não
  é totalmente necessária para o nosso caso uma vez que queremos apenas escrever e ler.

# Open named pipes:
int fd = open(const char *pathname, int flags);
flags: O_RDONLY / O_WRONLY

- Nota para tomar: Ao fazer open() de um FIFO com O_RDONLY, este pipe ficará bloqueado até uso do O_WRONLY, o mesmo 
  acontece ao contrário, se fizermos O_WRONLY primeiro, bloqueamos até O_RDONLY;

- Para servidores, quando abrimos um pipe em O_RDONLY, é necessário espelhar essa abertura pelo cliente e vice-versa,
  ou seja, de forma a evitar deadlocks, é mais que necessário garantir esta lógica.

# Open and Read named pipes:
ssize_t write(int fd, const void *buf, size_t count);
ssize_t read(int fd, void *buf, size_t count);

- close(fd) para fechar e libertar o trinco;
- unlink(pathname) para apagar o FIFO totalmente

# Estrutura dos pipes no projeto
- FIFO de Registo (Servidor): Criado pelo servidor. 
  Todos os clientes escrevem aqui (O_WRONLY) apenas para pedir início de sessão.

- FIFO de Pedido (req_pipe_path): Criado pelo cliente (mkfifo). 
  O cliente escreve (O_WRONLY) e a thread trabalhadora do servidor lê (O_RDONLY).

- FIFO de Resposta (resp_pipe_path): Criado pelo cliente (mkfifo). 
  A thread trabalhadora do servidor escreve (O_WRONLY) e o cliente lê (O_RDONLY).

- No cliente (cloudIst_disconnect): Fazes close() aos dois pipes e unlink() aos dois pipes (req_pipe e resp_pipe),
  porque aquela sessão acabou e esses pipes privados não voltam a ser usados;
- No servidor: Nunca faz unlink() ao FIFO de registo enquanto estiver a correr (senão novos clientes não o encontram);
  só faz unlink() ao FIFO de registo quando o próprio servidor encerrar.

# Falhas com FIFOS
Quando criarmos FIFOS com o mkfifo(), devemos verificar se == -1, se sim, damos perror("mkfifo");


## Signals
--------------
