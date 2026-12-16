"""Black-box tests: compiled Gon-On -> GVM -> TCP and real DeathBoobs.
Required: GVM_BINARY, SERVER_TEST_ROOT (ext4); optional SERVER_MODULE.
"""
import hashlib
import hmac
import os
from pathlib import Path
import secrets
import shutil
import socket
import struct
import subprocess
import tempfile
import time
import unittest
from concurrent.futures import ThreadPoolExecutor
import threading

ROOT = Path(__file__).resolve().parents[1]
MAP = '1 1 7 0 0 0 0 -1000000 -1000000 1000000 1000000 1000000 0'.split()
def now():
    return str(time.time_ns() // 1_000_000)

class Peer:
    def __init__(self, port):
        self.socket = socket.create_connection(('127.0.0.1', port), 3)
        # TCG runs the same native binary without hardware acceleration.
        self.socket.settimeout(20)
        self.seq, self.events = 0, []
    def receive(self):
        def exact(n):
            data = b''
            while len(data) < n:
                part = self.socket.recv(n - len(data))
                if not part:
                    raise EOFError('closed')
                data += part
            return data
        size = struct.unpack('!I', exact(4))[0]
        assert size <= 1_048_576, size
        head, body = exact(size).decode().split('\n', 1)
        return head.split('\t'), body
    def request(self, cmd, fields=()):
        self.seq += 1
        data = (f'GM2\tREQ\t{self.seq}\t{cmd}\n' + '\t'.join(map(str, fields))).encode()
        self.socket.sendall(struct.pack('!I', len(data)) + data)
        while True:
            head, body = self.receive()
            if head[1] == 'EVT':
                self.events.append((head[3], body.split('\t')))
            else:
                assert head[:4] == ['GM2', 'RES', str(self.seq), cmd], head
                return head[4], body
    def ok(self, cmd, fields=()):
        status, body = self.request(cmd, fields)
        assert status == 'OK', (cmd, status, body)
        return body.split('\t')
    def error(self, code, cmd, fields=()):
        status, body = self.request(cmd, fields)
        assert status == 'ERR' and body.split('\t')[0] == code, (cmd, status, body, code)
        return body.split('\t')
    def stream(self, cmd, group):
        status, body = self.request(cmd, [group])
        assert status == 'OK', body
        begin, rows = body.split('\t'), []
        assert begin[0] == 'BEGIN', body
        while True:
            head, body = self.receive()
            assert head == ['GM2', 'RES', str(self.seq), cmd, 'OK'], head
            parts = body.split('\n')
            fields = parts[0].split('\t')
            if fields[0] == 'END':
                return begin, rows
            assert fields[0] == 'PAGE' and int(fields[-1]) == len(parts)-1 <= 32, body
            rows.extend(row.split('\t') for row in parts[1:])
    def event(self, name):
        for i, (kind, body) in enumerate(self.events):
            if kind == name:
                return self.events.pop(i)[1]
        while True:
            head, body = self.receive()
            assert head[1] == 'EVT', head
            if head[3] == name:
                return body.split('\t')
            self.events.append((head[3], body.split('\t')))
    def close(self):
        self.socket.close()

class ServerTests(unittest.TestCase):
    def setUp(self):
        self.module = Path(os.getenv('SERVER_MODULE', ROOT/'build/server.albc'))
        self.assertTrue(self.module.is_file(), 'Серверный модуль server.albc ещё не собран')
        self.vm = os.environ['GVM_BINARY']
        self.root = Path(tempfile.mkdtemp(prefix='gm1-', dir=os.environ['SERVER_TEST_ROOT']))
        self.data = self.root/'tactical-backend'
        self.data.mkdir()
        self.master = secrets.token_hex(32)
        self.credentials = {n: secrets.token_hex(32) for n in ['owner','guest','stranger']}
        with socket.socket() as sock:
            sock.bind(('127.0.0.1', 0))
            self.port = sock.getsockname()[1]
        conf = dict(listen_port=self.port, public_ipv4='127.0.0.1', public_port=self.port,
                    server_id='test-server', server_master_key=self.master,
                    max_connections=32, max_queue=64, max_points=1000)
        (self.data/'server.conf').write_text('\n'.join(f'{k}\t{v}' for k,v in conf.items()))
        (self.data/'identities.conf').write_text('\n'.join(f'{k}\t{v}' for k,v in self.credentials.items()))
        (self.data/'maps.conf').write_text('\t'.join(MAP))
        self.peers, self.op = [], 0
        self.start()
    def start(self):
        self.log = (self.root/'vm.log').open('ab')
        fifo = self.root/'output'
        if not fifo.exists():
            os.mkfifo(fifo)
        self.output = os.open(fifo, os.O_RDWR | os.O_NONBLOCK)
        self.process = subprocess.Popen([self.vm,'--stdout-path',str(fifo),'--app-id','tactical-backend','--data-root',str(self.root),
                                        '--assets-root',str(self.root),str(self.module)], stdout=self.log,stderr=self.log)
        end = time.monotonic()+20
        while time.monotonic() < end:
            self.assertIsNone(self.process.poll(), (self.root/'vm.log').read_text(errors='replace'))
            try:
                socket.create_connection(('127.0.0.1',self.port),.1).close()
                return
            except OSError:
                time.sleep(.025)
        self.fail('server did not listen: '+(self.root/'vm.log').read_text(errors='replace'))
    def stop(self):
        self.process.terminate()
        try:
            self.process.wait(timeout=4)
        except subprocess.TimeoutExpired:
            self.process.kill()
            self.process.wait()
        self.log.close()
        os.close(self.output)
    def tearDown(self):
        for peer in self.peers:
            peer.close()
        self.stop()
        shutil.rmtree(self.root)
    def peer(self, name='owner'):
        peer = Peer(self.port)
        self.peers.append(peer)
        result = peer.ok('HELLO',[name,self.credentials[name],name.title()])
        self.assertEqual(result[2], 'GM2')
        return peer
    def operation(self):
        self.op += 1
        return str(self.op)
    def group(self, owner):
        group = owner.ok('CREATE_GROUP',[self.operation(),now(),'Team',*MAP])[0]
        invite = owner.ok('CREATE_INVITE',[group,self.operation(),now()])
        owner.stream('OPEN_GROUP',group)
        return group, invite[-1].split(':')[-1]
    def joined(self):
        owner = self.peer()
        group, code = self.group(owner)
        guest = self.peer('guest')
        guest.ok('JOIN_GROUP',[group,self.operation(),now(),code])
        guest.stream('OPEN_GROUP',group)
        return owner,guest,group
    def detection(self, group, x='10'):
        return [group,self.operation(),'7',now(),'',x,'-20','9000','3000','','00ff']
    def test_create_join_save_broadcast(self):
        owner,guest,group = self.joined()
        ack = owner.ok('ADD_DETECTION',self.detection(group))
        self.assertEqual(ack[-1],'0')
        self.assertEqual(owner.event('POINT_ADDED'),guest.event('POINT_ADDED'))
        begin,rows = guest.stream('SYNC',group)
        self.assertEqual(len(rows),1)
        self.assertEqual(rows[0][3:],['10','-20'])
        self.assertEqual(begin[5],ack[5])
    def test_request_immediately_after_snapshot(self):
        owner = self.peer(); group,_ = self.group(owner)
        for i in range(20):
            owner.stream('SYNC',group)
            self.assertEqual(owner.ok('PING')[0], 'PONG')
    def test_repeat_and_conflict(self):
        owner,guest,group = self.joined()
        command = self.detection(group)
        result = owner.ok('ADD_DETECTION',command)
        replay = owner.ok('ADD_DETECTION',command)
        self.assertEqual(result[:-1],replay[:-1])
        self.assertEqual(replay[-1],'1')
        changed = command.copy(); changed[5] = '11'
        owner.error('operation_conflict','ADD_DETECTION',changed)
        self.assertEqual(len(guest.stream('SYNC',group)[1]),1)
    def test_legacy_replay_and_mixed_pages(self):
        self.stop()
        fifo = self.root / 'output'
        reader = os.open(fifo, os.O_RDWR | os.O_NONBLOCK)
        try:
            subprocess.run([self.vm, '--stdout-path', str(fifo), '--app-id', 'tactical-backend',
                            '--data-root', str(self.root), '--assets-root', str(self.root),
                            str(self.module.with_name('legacy.albc'))], check=True, timeout=60)
            self.assertIn(b'MIXED PASS', os.read(reader,4096))
        finally:
            os.close(reader)
            self.start()
        owner = self.peer()
        expected = [['33','33','1','59938630','30314130'], ['67','67','1','59938630','30314130']]
        self.assertEqual(owner.stream('OPEN_GROUP','1')[1],expected)
        original = ['1','2','7','1100','','10','-20','9000','3000','','00ff']
        self.assertEqual(owner.ok('REPLAY_LEGACY_DETECTION',original),['1','2','1','1','2','2','1'])
        self.assertEqual(owner.stream('SYNC','1')[1],expected)
        self.assertEqual(owner.events,[])
        original[6] = '-21'
        owner.error('operation_conflict','REPLAY_LEGACY_DETECTION',original)
        owner.error('operation_conflict','ADD_DETECTION',original)

    def test_pagination(self):
        owner = self.peer(); group,_ = self.group(owner)
        for i in range(35):
            owner.ok('ADD_DETECTION',self.detection(group,str(i)))
        rows = owner.stream('SYNC',group)[1]
        self.assertEqual(len(rows),35)
        self.assertEqual(len({r[0] for r in rows}),35)
    def test_authentication(self):
        peer = Peer(self.port); self.peers.append(peer)
        peer.error('unauthenticated','CREATE_GROUP',[self.operation(),now(),'X',*MAP])
        peer.error('unauthenticated','HELLO',['owner','incorrect','Owner'])
    def test_permissions(self):
        owner,guest,group = self.joined()
        self.peer('stranger').error('membership_inactive','OPEN_GROUP',[group])
        guest.error('forbidden','CREATE_INVITE',[group,self.operation(),now()])
        guest.error('forbidden','CLOSE_GROUP',[group,self.operation(),now()])
    def test_leave_and_replay(self):
        owner,guest,group = self.joined(); command = self.detection(group)
        result = guest.ok('ADD_DETECTION',command)
        guest.ok('LEAVE_GROUP',[group,self.operation(),now()])
        guest.event('GROUP_ACCESS_ENDED')
        self.assertEqual(guest.ok('ADD_DETECTION',command)[:-1],result[:-1])
        guest.error('membership_inactive','OPEN_GROUP',[group])
    def test_close(self):
        owner,guest,group = self.joined()
        owner.ok('ADD_DETECTION',self.detection(group))
        owner.ok('CLOSE_GROUP',[group,self.operation(),now()])
        guest.event('GROUP_CLOSED')
        guest.error('group_closed','ADD_DETECTION',self.detection(group))
        self.assertEqual(len(guest.stream('SYNC',group)[1]),1)
    def test_invite_hmac_and_revoke(self):
        owner = self.peer(); group,_ = self.group(owner)
        op = self.operation(); command = [group,op,now()]
        invite = owner.ok('CREATE_INVITE',command)
        expected = hmac.new(bytes.fromhex(self.master),f'GM1-INVITE\ttest-server\t{group}\t1\t{op}'.encode(),hashlib.sha256).hexdigest()
        self.assertEqual(invite[-1].split(':')[-1],expected)
        owner.ok('REVOKE_INVITE',[group,self.operation(),now(),invite[2]])
        self.peer('guest').error('invalid_invite','JOIN_GROUP',[group,self.operation(),now(),expected])
        replay = owner.ok('CREATE_INVITE',command)
        self.assertEqual(replay[-1],invite[-1]); self.assertEqual(replay[-2],'1')
    def test_update_and_members(self):
        owner,guest,group = self.joined(); begin,_ = owner.stream('SYNC',group)
        owner.ok('UPDATE_GROUP',[group,self.operation(),begin[4],'Renamed'])
        self.assertEqual(guest.event('GROUP_CHANGED')[-1],'Renamed')
        owner.error('version_conflict','UPDATE_GROUP',[group,self.operation(),'1','Old'])
        self.assertEqual({r[1] for r in owner.stream('GET_MEMBERS',group)[1]},{'Owner','Guest'})
    def test_restart(self):
        owner = self.peer(); group,_ = self.group(owner); command = self.detection(group)
        ack = owner.ok('ADD_DETECTION',command)
        self.stop(); self.start(); peer = self.peer()
        self.assertEqual(len(peer.stream('OPEN_GROUP',group)[1]),1)
        replay = peer.ok('ADD_DETECTION',command)
        self.assertEqual(replay[:-1],ack[:-1]); self.assertEqual(replay[-1],'1')
    def test_validation(self):
        owner = self.peer()
        owner.error('invalid_message','CREATE_GROUP',['01',now(),'X',*MAP])
        owner.error('invalid_message','UNKNOWN',[])
        group,_ = self.group(owner)
        for lat, lon in [('90000001','0'),('-90000001','0'),('0','180000001'),('0','-180000001')]:
            command = self.detection(group,lat)
            command[6] = lon
            self.assertEqual(owner.error('invalid_message','ADD_DETECTION',command)[1],'NOT_SAVED')
        old = self.detection(group)
        self.assertEqual(owner.error('legacy_detection_not_saved','REPLAY_LEGACY_DETECTION',old)[1],'NOT_SAVED')
        self.assertEqual(owner.stream('SYNC',group)[1],[])

    def test_geo_limits_and_format_conflict(self):
        owner = self.peer()
        group,_ = self.group(owner)
        pairs = [('59938630','30314130'),('-90000000','180000000'),('90000000','-180000000'),('0','0')]
        for lat, lon in pairs:
            command = self.detection(group,lat)
            command[6] = lon
            owner.ok('ADD_DETECTION',command)
            self.assertEqual(owner.event('POINT_ADDED')[-2:],[lat,lon])
        owner.error('operation_conflict','REPLAY_LEGACY_DETECTION',command)
        self.assertEqual([tuple(r[3:]) for r in owner.stream('SYNC',group)[1]],pairs)
    def test_create_group_replay_keeps_original_result(self):
        owner = self.peer()
        command = [self.operation(),now(),'Original',*MAP]
        first = owner.ok('CREATE_GROUP',command)
        replay = owner.ok('CREATE_GROUP',command)
        self.assertEqual(first[:-1],replay[:-1]); self.assertEqual(replay[-1],'1')
        changed = command.copy(); changed[2] = 'Different'
        owner.error('operation_conflict','CREATE_GROUP',changed)
    def test_join_replay_after_revocation_and_leave(self):
        owner = self.peer(); group,code = self.group(owner); guest = self.peer('guest')
        join = [group,self.operation(),now(),code]
        first = guest.ok('JOIN_GROUP',join); guest.stream('OPEN_GROUP',group)
        guest.ok('LEAVE_GROUP',[group,self.operation(),now()]); guest.event('GROUP_ACCESS_ENDED')
        replay = guest.ok('JOIN_GROUP',join)
        self.assertEqual(first[:-1],replay[:-1]); self.assertEqual(replay[-1],'1')
        guest.error('membership_inactive','OPEN_GROUP',[group])
    def test_lost_ack_does_not_duplicate_committed_point(self):
        owner,guest,group = self.joined(); command = self.detection(group)
        owner.seq += 1
        data = (f'GM2\tREQ\t{owner.seq}\tADD_DETECTION\n'+'\t'.join(command)).encode()
        owner.socket.sendall(struct.pack('!I',len(data))+data)
        guest.event('POINT_ADDED')  # Proves commit without consuming the author's ACK.
        owner.close(); reconnected = self.peer()
        self.assertEqual(len(reconnected.stream('OPEN_GROUP',group)[1]),1)
        self.assertEqual(reconnected.ok('ADD_DETECTION',command)[-1],'1')
    def test_closed_receiver_does_not_prevent_other_delivery(self):
        owner,guest,group = self.joined(); guest.close()
        owner.ok('ADD_DETECTION',self.detection(group))
        owner.event('POINT_ADDED')
        self.assertEqual(len(owner.stream('SYNC',group)[1]),1)
    def test_connection_churn_releases_slots(self):
        owner = self.peer()
        for i in range(40):
            peer = Peer(self.port); peer.close()
            time.sleep(.025)
        time.sleep(.15)
        self.assertEqual(owner.ok('PING')[0],'PONG')
        self.assertEqual(self.peer('guest').ok('PING')[0],'PONG')
    def test_clock_and_large_operation_ids(self):
        owner = self.peer()
        owner.error('invalid_time','CREATE_GROUP',[self.operation(),'1','Old',*MAP])
        result = owner.ok('CREATE_GROUP',['18446744073709551615',now(),'Large ID',*MAP])
        self.assertEqual(result[1],'18446744073709551615')
        owner.error('invalid_message','CREATE_GROUP',['18446744073709551616',now(),'Overflow',*MAP])
    def test_empty_snapshot_replaces_map_and_group_switch(self):
        owner = self.peer(); group1,_ = self.group(owner)
        owner.ok('ADD_DETECTION',self.detection(group1))
        group2,_ = self.group(owner)
        self.assertEqual(owner.stream('SYNC',group2)[1],[])
        owner.error('forbidden','ADD_DETECTION',self.detection(group1))
        self.assertEqual(len(owner.stream('OPEN_GROUP',group1)[1]),1)
    def test_startup_rejects_invalid_identity_registry(self):
        self.stop()
        (self.data/'identities.conf').write_text('owner\tshort-secret')
        try:
            self.start()
        except AssertionError:
            message = os.read(self.output,65536).decode()
            self.assertIn('invalid identities',message)
            return
        self.fail('server accepted an invalid identity registry')
    def test_parallel_clients_receive_every_ack(self):
        owner,guest,group = self.joined()
        peers = [owner,guest] + [self.peer('owner' if i%2==0 else 'guest') for i in range(6)]
        for peer in peers[2:]:
            peer.stream('OPEN_GROUP',group)
        commands = [[self.detection(group,str(worker*10+i)) for i in range(2)] for worker in range(8)]
        barrier = threading.Barrier(8)
        def publish(index):
            barrier.wait(timeout=10)
            return [peers[index].ok('ADD_DETECTION',command) for command in commands[index]]
        with ThreadPoolExecutor(max_workers=8) as pool:
            replies = list(pool.map(publish,range(8)))
        self.assertEqual(sum(map(len,replies)),16)
        self.assertEqual(len(owner.stream('SYNC',group)[1]),16)
    def test_close_rejects_time_before_saved_capture(self):
        owner = self.peer(); group,_ = self.group(owner)
        command = self.detection(group)
        command[3] = str(int(now())+5000)
        owner.ok('ADD_DETECTION',command)
        owner.error('invalid_time','CLOSE_GROUP',[group,self.operation(),now()])

if __name__ == '__main__':
    unittest.main(verbosity=2)
