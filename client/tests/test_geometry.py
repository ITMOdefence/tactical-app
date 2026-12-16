"""Compile projection tests against the actual mapAxis in client.al; run on Linux GVM."""
import argparse
from pathlib import Path
import subprocess
import tempfile

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--compiler')
    p.add_argument('--run-module',type=Path,help='Run a module already compiled on another host')
    p.add_argument('--vm')
    a=p.parse_args()
    if a.run_module:
        module=a.run_module.resolve()
    else:
        if not a.compiler:p.error('Provide --compiler or --run-module')
        root=Path(__file__).resolve().parents[1]
        source=(root/'client.al').read_text()
        start=source.index('fun mapAxis(');end=source.index('\nfun plotMap(',start)
        cases=[
         (-1000000,-1000000,1000000,2000000,0),
         (1000000,-1000000,1000000,2000000,576),
         (0,-1000000,1000000,2000000,288),
         (-100,-100,100,400,144), (100,-100,100,400,432),
         (150,100,200,20000,288),
         (-1000001,-1000000,1000000,2000000,-1),
         (1000001,-1000000,1000000,2000000,-1),
         (0,0,0,0,-1), (0,100,-100,200,-1),
         (0,-100,100,199,-1), (0,-100,100,0,-1),
         (0,-1000001,1000000,2000000,-1),
         (0,-1000000,1000001,2000000,-1),
         (0,-100,100,2000001,-1),
        ]
        code=source[start:end]+'\nfun main() {\n    var failed = 0;\n'
        for n,case in enumerate(cases):
         args=','.join(map(str,case[:4]));expected=case[4]
         code+=f'    if (mapAxis({args}) != {expected}) {{ println("FAIL {n}"); failed = failed + 1; }}\n'
        code+='    if (failed == 0) { println("GEOMETRY PASS 15"); }\n}\n'
        build=root/'build';build.mkdir(exist_ok=True)
        path=build/'geometry.al';module=build/'geometry.albc';path.write_text(code)
        subprocess.run([a.compiler,str(path),'-o',str(module)],check=True)
        print('Compiled 15 actual Gon-On projection cases')
    if a.vm:
        import os,select
        with tempfile.TemporaryDirectory(prefix='tactical-geometry-') as tmp:
            directory=Path(tmp);fifo=directory/'stdout';os.mkfifo(fifo)
            fd=os.open(fifo,os.O_RDWR|os.O_NONBLOCK)
            try:
                result=subprocess.run([a.vm,'--app-id','geometry-test','--data-root',str(directory),
                    '--assets-root',str(directory),'--stdout-path',str(fifo),str(module)],timeout=30)
                output=b''
                while select.select([fd],[],[],0)[0]:output+=os.read(fd,65536)
                assert result.returncode==0 and b'GEOMETRY PASS 15\n' in output and b'FAIL' not in output,output
                print(output.decode(),end='')
            finally:os.close(fd)


if __name__ == "__main__":main()
