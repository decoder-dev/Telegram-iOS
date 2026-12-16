"""Source contracts for the M159 managed media port. Runtime QA is also required."""
from pathlib import Path
import sys
import unittest

ROOT = Path(sys.argv.pop(1)).resolve() / 'tgcalls'

def read(name):
    return (ROOT / name).read_text(encoding='utf-8')

class ManagedMedia(unittest.TestCase):
    def test_managed_sockets_do_not_fall_back_to_direct(self):
        factory = read('v2/ManagedSocketFactory.cpp')
        self.assertIn('return CreateSocks5UdpSocket(', factory)
        self.assertIn('const webrtc::PacketSocketTcpOptions &) override { return nullptr; }', factory)
        self.assertIn('address.IsLoopbackIP()', factory)
        self.assertIn('IsSafeManagedAddress', factory)

    def test_call_routes_are_filtered(self):
        native = read('v2/NativeNetworkingImpl.cpp')
        for text in ('IsValidManagedProxy', 'CreateManagedPacketSocketFactory', 'webrtc::CF_NONE', 'IsSafeManagedAddress'):
            self.assertIn(text, native)
        reflector = read('v2/ReflectorPort.cpp')
        self.assertIn('std::make_unique<Socks5ProxySocket>', reflector)
        group = read('group/GroupNetworkManager.cpp')
        self.assertIn('IsSafeManagedAddress(candidate.address())', group)
        self.assertIn('setTerminalFailure()', group)

    def test_recording_and_negotiation(self):
        for name in ('InstanceV2Impl.cpp', 'InstanceV2CompatImpl.cpp', 'InstanceV2ReferenceImpl.cpp'):
            source = read('v2/' + name)
            for text in ('JokerAudioRecorder', 'onCapture(', 'onRender('):
                self.assertIn(text, source)
        self.assertIn('_pendingOutgoingOffer.reset();\n                _needNegotiation = true;', read('v2/ContentNegotiation.cpp'))

if __name__ == '__main__':
    unittest.main()
