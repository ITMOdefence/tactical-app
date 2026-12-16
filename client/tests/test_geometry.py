"""Compile coordinate, source selection and frame tests; run on Linux GVM."""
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
        # Only the OS window and I/O handlers are omitted. The same form parser,
        # state transitions, preview rules and MAP1 encoder run on the real VM.
        classes=source[:source.index('fun input(')].replace('    val window: WindowRef;', '')
        classes=classes.replace('window: WindowRef, ', '').replace('this.window = window;', '')
        preview=source[source.index('fun hasPointPreview('):source.index('fun cancelPointPreview(')]
        position=(root/'position.al').read_text()
        position=position[:position.index('fun pollPosition(')] + position[position.index('fun positionStatus('):]
        position=position[:position.index('fun plotMap(')] + 'fun plotMap(state: AppState) {}'
        photo=(root/'photo-screen.al').read_text().split('fun clearPhotoResult(')[0]
        code=chr(10).join([(root/'session.al').read_text(),photo,classes,preview,position,
                         (root/'tests/geometry_cases.al').read_text()])
        build=root/'build';build.mkdir(exist_ok=True)
        path=build/'geometry.al';module=build/'geometry.albc';path.write_text(code)
        subprocess.run([a.compiler,str(path),'-o',str(module)],check=True)
        print('Compiled Gon-On position and MAP1 cases')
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
                assert result.returncode==0 and b'GEOMETRY PASS\n' in output and b'FAIL' not in output,output
                print(output.decode(),end='')
            finally:os.close(fd)


if __name__ == "__main__":main()
