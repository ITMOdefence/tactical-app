/* PUNos single-application session: genuine devices, shell activation and GVM.
 * Built freestanding against the pinned PUNos CRT, libraries and syscall wrappers. */
#include <gui/protocol.h>
#include <special/ipc.h>
#include <punos/syscall/syscall.h>

extern i64 __punos_syscall0(i64 number);
extern i64 __punos_syscall2(i64 number, i64 a, i64 b);
extern i64 __punos_syscall3(i64 number, i64 a, i64 b, i64 c);
extern i64 __punos_syscall4(i64 number, i64 a, i64 b, i64 c, i64 d);
static volatile i32 stopping;
static i32 console = -1;
static bool client_ready;
static const struct timespec delay = { 0, 10000000 };
static void pause_short(void) { (void)nanosleep(&delay, 0); }
static usize length(const char *s) { usize n=0; while(s[n]) ++n; return n; }
static void say(const char *s) { if(console>=0) (void)write(console,s,length(s)); }
static bool contains(const char *s,const char *q) {
    for(usize i=0;s[i];++i) { usize j=0; while(q[j]&&s[i+j]==q[j]) ++j; if(!q[j]) return true; }
    return false;
}
static void stop_signal(i32 sig) { (void)sig; stopping=1; }
static void digits(char *out,u32 n) { if(n>=10) { out[0]=(char)('0'+n/10); out[1]=(char)('0'+n%10); out[2]=0; } else { out[0]=(char)('0'+n); out[1]=0; } }
static i32 fifo(const char *path) {
    i64 result=__punos_syscall3(133,(i64)path,0010000|0600,0);
    if(result<0 && result!=-EEXIST) return -1;
    return open(path,O_RDWR|O_NONBLOCK|O_CLOEXEC,0);
}
static void loopback(void) {
    u8 request[40]={0}; request[0]='l'; request[1]='o';
    i32 fd=socket(AF_INET,2|SOCK_CLOEXEC,0);
    if(fd<0) return;
    if(ioctl(fd,0x8913,(unsigned long)request)==0) {
        request[16]|=1; (void)ioctl(fd,0x8914,(unsigned long)request);
    }
    (void)close(fd);
}
static pid_t launch(char *const args[]) {
    pid_t pid=fork();
    if(pid==0) { char *const env[]={0}; (void)execve(args[0],args,env); exit(127); }
    return pid;
}
static bool token_parse(const char *s,u8 token[32]) {
    for(usize i=0;i<32;++i) {
        u8 value=0;
        for(usize j=0;j<2;++j) {
            char c=s[2*i+j]; u8 d;
            if(c>='0'&&c<='9') d=(u8)(c-'0'); else if(c>='a'&&c<='f') d=(u8)(c-'a'+10); else return false;
            value=(u8)(value*16+d);
        }
        token[i]=value;
    }
    return s[64]==0;
}
static ErrorCode shell_exchange(IpcConnectionHandle c,u32 type,u8 *bytes,usize size,u32 expected) {
    IpcMessage message={type,{bytes,size}}; bool pending=true;
    ErrorCode code=ipc_connection_send(c,&message);
    for(usize i=0;code==CORE_OK && pending && i<300 && !stopping;++i) {
        code=ipc_connection_flush(c,&pending); if(pending) pause_short();
    }
    if(code!=CORE_OK||pending) return CORE_IO_ERROR;
    for(usize i=0;i<300&&!stopping;++i) {
        IpcReceiveStatus status;
        code=ipc_connection_receive(c,&status,&message);
        if(code!=CORE_OK||status==IPC_RECEIVE_STATUS_PEER_CLOSED) return CORE_IO_ERROR;
        if(status==IPC_RECEIVE_STATUS_MESSAGE) {
            GuiBasicResult result;
            code=gui_decode_basic_result(&message,expected,&result);
            (void)ipc_message_destroy(&message);
            if(code==CORE_OK) return result.error;
        }
        pause_short();
    }
    return CORE_TIMEOUT;
}
static IpcConnectionHandle shell_open(u8 token[32]) {
    String endpoint={(char *)"/run/punos/windowserv.sock",26};
    IpcConnectionHandle connection=0;
    if(ipc_connection_begin_connect(&endpoint,&connection)!=CORE_OK) return 0;
    IpcConnectionState status=IPC_CONNECTION_STATE_CONNECTING;
    for(usize i=0;i<300 && status==IPC_CONNECTION_STATE_CONNECTING && !stopping;++i) {
        if(ipc_connection_finish_connect(connection,&status)!=CORE_OK) break;
        if(status==IPC_CONNECTION_STATE_CONNECTING) pause_short();
    }
    if(status!=IPC_CONNECTION_STATE_OPEN) { (void)ipc_connection_close(&connection); return 0; }
    GuiShellBindRequest bind={.prefix={GUI_PROTOCOL_VERSION,1}};
    for(usize i=0;i<32;++i) bind.shell_token[i]=token[i];
    u8 payload[64]; usize size;
    if(gui_encode_shell_bind(&bind,(Bytes){payload,sizeof(payload)},&size)!=CORE_OK ||
       shell_exchange(connection,GUI_WINDOW_BIND_SHELL,payload,size,GUI_WINDOW_BIND_SHELL_RESULT)!=CORE_OK) {
        (void)ipc_connection_close(&connection); return 0;
    }
    return connection;
}
static void drain(i32 fd) {
    static usize matched;
    const char *marker="GM2 CLIENT READY\n";
    char bytes[1024]; ssize_t n;
    do {
        n=read(fd,bytes,sizeof(bytes));
        if(n>0&&console>=0) (void)write(console,bytes,(usize)n);
        for(ssize_t i=0;i<n;++i) {
            if(bytes[i]==marker[matched]) ++matched;
            else matched=bytes[i]==marker[0]?1:0;
            if(!marker[matched]) { client_ready=true; matched=0; }
        }
    } while(n>0);
}
static bool server_ready(void) {
    struct sockaddr_in address={.sin_family=AF_INET,.sin_port=0x8813,.sin_addr={0x0100007f}};
    i32 fd=socket(AF_INET,SOCK_STREAM|SOCK_NONBLOCK|SOCK_CLOEXEC,0);
    if(fd<0) return false;
    i32 code=connect(fd,(struct sockaddr *)&address,sizeof(address));
    if(code!=0 && errno==EINPROGRESS) {
        struct timespec d={0,20000000}; (void)nanosleep(&d,0);
        i32 error=-1; socklen_t size=sizeof(error);
        code=getsockopt(fd,SOL_SOCKET,SO_ERROR,&error,&size); if(code==0) code=error;
    }
    (void)close(fd); return code==0;
}
struct InputEvent { i64 seconds,microseconds; u16 type,code; i32 value; };
static bool power_key(i32 *fds,usize count) {
    for(usize i=0;i<count;++i) {
        struct InputEvent e;
        while(read(fds[i],&e,sizeof(e))==sizeof(e)) if(e.type==1&&e.code==88&&e.value==1) return true;
    }
    return false;
}
int main(int argc,char **argv,char **envp) {
    (void)envp; u8 token[32];
    console=open("/dev/console",O_WRONLY|O_CLOEXEC,0);
    if(argc!=2||length(argv[1])!=78||!token_parse(argv[1]+14,token)) { say("PUNos session: invalid shell token\n"); return 1; }
    struct sigaction action={.sa_handler=stop_signal}; (void)sigaction(SIGTERM,&action,0); (void)sigaction(SIGINT,&action,0);
    loopback();
    for(usize i=0;i<200 && !stopping;++i) { pause_short(); } /* USB device enumeration */
    char devices[32][40]; char *ioargs[34]={(char *)"/punos/bin/IOserv"}; i32 inputfds[32]; usize count=0;
    for(u32 n=0;n<32;++n) {
        char number[4]; digits(number,n);
        char path[80]="/sys/class/input/event"; usize at=length(path);
        for(usize j=0;number[j];++j) path[at++]=number[j];
        const char *suffix="/device/name"; for(usize j=0;suffix[j];++j) path[at++]=suffix[j]; path[at]=0;
        i32 fd=open(path,O_RDONLY|O_CLOEXEC,0); if(fd<0) continue;
        char name[128]={0}; ssize_t got=read(fd,name,sizeof(name)-1); (void)close(fd); if(got<=0) continue;
        if(!contains(name,"keyboard")&&!contains(name,"Keyboard")&&!contains(name,"AT Translated")&&
           !contains(name,"mouse")&&!contains(name,"Mouse")&&!contains(name,"Tablet")&&!contains(name,"tablet")) continue;
        say("PUNos session: input device: "); say(name);
        const char *prefix="--device=/dev/input/event"; at=0;
        for(usize j=0;prefix[j];++j) devices[count][at++]=prefix[j];
        for(usize j=0;number[j];++j) { devices[count][at++]=number[j]; }
        devices[count][at]=0;
        ioargs[count+1]=devices[count]; inputfds[count]=open(devices[count]+9,O_RDONLY|O_NONBLOCK|O_CLOEXEC,0);
        ++count;
    }
    ioargs[count+1]=0;
    pid_t io=launch(ioargs);
    say(count ? "PUNos session: IOserv started with native input devices\n" :
                "PUNos session: WARNING: no keyboard or pointer found\n");
    i32 serverfifo=fifo("/run/punos/backend.stdout"),clientfifo=fifo("/run/punos/client.stdout");
    if(serverfifo<0||clientfifo<0) return 2;
    char *serverargs[]={(char *)"/punos/bin/gon-on-vm",(char *)"--app-id",(char *)"tactical-backend",
        (char *)"--data-root",(char *)"/data/apps",(char *)"--assets-root",(char *)"/punos/assets",
        (char *)"--stdout-path",(char *)"/run/punos/backend.stdout",(char *)"/punos/apps/tactical-backend/server.albc",0};
    pid_t server=launch(serverargs); bool ready=false;
    for(usize n=0;n<1000&&!stopping;++n) { drain(serverfifo); if(server_ready()) { ready=true; break; } pause_short(); }
    if(!ready) { say("PUNos session: backend not ready\n"); stopping=1; }
    char *clientargs[]={(char *)"/punos/bin/gon-on-vm",(char *)"--app-id",(char *)"tactical-client",
        (char *)"--data-root",(char *)"/data/apps",(char *)"--assets-root",(char *)"/punos/assets",
        (char *)"--stdout-path",(char *)"/run/punos/client.stdout",(char *)"/punos/apps/tactical-client/client.albc",0};
    pid_t client=stopping?-1:launch(clientargs);
    IpcConnectionHandle shell=0; bool activated=false; u64 request=2;
    say("PUNos session: client started; F12 powers off safely\n");
    bool power=false;
    while(!stopping) {
        drain(serverfifo); drain(clientfifo);
        if(!shell) shell=shell_open(token);
        /* Scene visibility requires an already committed buffer. GVM's ready
         * marker follows its first present; activating earlier suspends the
         * window when compositorserv rejects visibility with INVALID_STATE. */
        if(shell&&!activated&&client_ready) {
            GuiShellActivateRequest activate={.prefix={GUI_PROTOCOL_VERSION,request++},.window_id=1};
            u8 bytes[32]; usize size;
            if(gui_encode_shell_activate(&activate,(Bytes){bytes,sizeof(bytes)},&size)==CORE_OK &&
               shell_exchange(shell,GUI_SHELL_ACTIVATE,bytes,size,GUI_WINDOW_OPERATION_RESULT)==CORE_OK) {
                activated=true; say("PUNos session: application window active\n");
            }
        }
        i32 status;
        if(waitpid(client,&status,WNOHANG)==client) { say("PUNos session: client exited\n"); stopping=1; }
        if(waitpid(server,&status,WNOHANG)==server) { say("PUNos session: backend exited\n"); stopping=1; }
        if(power_key(inputfds,count)) { power=true; stopping=1; }
        pause_short();
    }
    if(client>0) { (void)kill(client,SIGTERM); }
    if(server>0) { (void)kill(server,SIGTERM); }
    if(io>0) { (void)kill(io,SIGTERM); }
    if(client>0) { (void)waitpid(client,0,0); }
    if(server>0) { (void)waitpid(server,0,0); }
    if(io>0) { (void)waitpid(io,0,0); }
    if(shell) (void)ipc_connection_close(&shell);
    (void)__punos_syscall0(162); /* sync the persistent ext4 volume */
    if(power) {
        if(__punos_syscall2(166,(i64)"/data",0)==0) say("PUNos session: data volume unmounted\n");
        else say("PUNos session: data volume synced; unmount busy\n");
        say("PUNos session: power off\n");
        (void)__punos_syscall4(169,0xfee1dead,0x28121969,0x4321fedc,0);
    }
    return stopping?0:1;
}
