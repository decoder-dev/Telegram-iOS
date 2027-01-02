"""Compatibility checks for the Telegram 13 integration workspace."""
import hashlib, pathlib, re, subprocess, unittest, shutil, tempfile
ROOT = pathlib.Path(__file__).resolve().parents[2]
BASE = '44cabf60d403c564b7a91034b5ad15df0acf0b3d'
# The original production contract remains the LF-normalized official
# swift_scheme.tl at TelegramMessenger/Telegram-iOS@4334a025cfdfcbf10ed5d98d5f07914797e7c19f.
OFFICIAL_SCHEMA_SHA256 = 'bfd957356a4ebe783345bae1dc4f1ccf0c26248fee1b5a60bf250e09b7d6f07e'
# Only the video codec declarations below are imported, byte-for-byte, from
# TelegramMessenger/Telegram-iOS@d5a326079a3a64df6dc82495d5d7dfd6c0441492,
# swift_scheme.tl lines 678 and 2490-2507 (complete upstream schema SHA256
# 86f721f63b370570859e56213ed1d42b903cbceba700cb56a2da173a0306eb5d).
# This does NOT import the rest of that newer schema or change currentLayer.
OFFICIAL_LEGACY_VIDEO = 'documentAttributeVideo#43c57c48 flags:# round_message:flags.0?true supports_streaming:flags.1?true nosound:flags.3?true duration:double w:int h:int preload_prefix_size:flags.2?int video_start_ts:flags.4?double video_codec:flags.5?string = DocumentAttribute;'
OFFICIAL_NEW_VIDEO = 'documentAttributeVideo#34b22519 flags:# round_message:flags.0?true supports_streaming:flags.1?true nosound:flags.3?true duration:double w:int h:int preload_prefix_size:flags.2?int video_start_ts:flags.4?double video_codec:flags.5?string display_metadata:flags.6?VideoMessageDisplayMetadata = DocumentAttribute;'
OFFICIAL_VIDEO_SUPPORT = """rect#2dc04837 x:int y:int w:int h:int = Rect;

videoMessageMappedTrack#c5f46c2a rect:Rect = VideoMessageMappedTrack;

videoMessageShapeCircle#eb155c78 = VideoMessageShape;
videoMessageShapeHeart#db716a17 = VideoMessageShape;
videoMessageShapeHexagon#3f7eac83 = VideoMessageShape;
videoMessageShapeSquircle#e7d6141a = VideoMessageShape;

videoMessageTrackEventDataTrackMap#eca706e7 flags:# primary:VideoMessageMappedTrack secondary:flags.0?VideoMessageMappedTrack = VideoMessageTrackEventData;
videoMessageTrackEventDataLayout#5617ad8a flags:# swapped:flags.0?true pip:flags.1?true = VideoMessageTrackEventData;
videoMessageTrackEventDataShape#1792bf72 shape:VideoMessageShape = VideoMessageTrackEventData;
videoMessageTrackEventDataPipMove#d0f23e7c x:int y:int = VideoMessageTrackEventData;
videoMessageTrackEventDataPipCorner#2423aeb9 flags:# left:flags.0?true bottom:flags.1?true = VideoMessageTrackEventData;

videoMessageTrackEvent#bf7291fb flags:# instant:flags.0?true pts:long data:VideoMessageTrackEventData = VideoMessageTrackEvent;

videoMessageDisplayMetadata#d42e08eb events:Vector<VideoMessageTrackEvent> = VideoMessageDisplayMetadata;

"""
LEGACY_VIDEO_ALIAS = OFFICIAL_LEGACY_VIDEO.replace('documentAttributeVideo#', 'documentAttributeVideoLegacy#', 1)
VIDEO_ATTRIBUTE_HUNK = LEGACY_VIDEO_ALIAS + '\n' + OFFICIAL_NEW_VIDEO + '\n'
VIDEO_SUPPORT_ANCHOR = 'walletStakingActionWithdrawPending#34e46ca8 = WalletStakingAction;\n\n'
FUNCTIONS_BOUNDARY = '---functions---\n'
VIDEO_SUPPORT_HUNK = VIDEO_SUPPORT_ANCHOR + OFFICIAL_VIDEO_SUPPORT + FUNCTIONS_BOUNDARY

def official_baseline_from_video_only_schema(schema):
 # One exact pair, one exact support hunk, no arbitrary deletion by regex.
 # The location of the old constructor and all surviving bytes are then
 # pinned by the original digest; support insertion is pinned at the boundary.
 if schema.count(VIDEO_ATTRIBUTE_HUNK) != 1:
  raise ValueError('expected exact legacy alias and official extended video attribute once')
 if schema.count(VIDEO_SUPPORT_HUNK) != 1:
  raise ValueError('expected exact official video support block once at the constructor/function boundary')
 normalized = schema.replace(VIDEO_ATTRIBUTE_HUNK, OFFICIAL_LEGACY_VIDEO + '\n', 1)
 normalized = normalized.replace(VIDEO_SUPPORT_HUNK, VIDEO_SUPPORT_ANCHOR + FUNCTIONS_BOUNDARY, 1)
 if hashlib.sha256(normalized.encode('utf-8')).hexdigest() != OFFICIAL_SCHEMA_SHA256:
  raise ValueError('non-video schema bytes differ from the pinned official baseline')
 return normalized

class StorageMigration(unittest.TestCase):
 def test_flatbuffer_declarations_are_unique(self):
  for path in (ROOT/'submodules/TelegramCore/FlatSerialization/Models').glob('*.fbs'):
   source=path.read_text(encoding='utf-8')
   source=re.sub(r'/\*.*?\*/|//[^\n]*', '', source, flags=re.S)
   names=re.findall(r'\b(?:table|struct|enum|union)\s+(\w+)',source)
   self.assertEqual(len(names),len(set(names)),path.name)
 def test_persisted_flatbuffer_union_prefixes(self):
  for path, union in [('submodules/TelegramCore/FlatSerialization/Models/RichText.fbs','RichText_Value'),('submodules/TelegramCore/FlatSerialization/Models/InstantPageBlock.fbs','InstantPageBlock_Value')]:
   old=subprocess.check_output(['git','show',BASE+':'+path],cwd=ROOT).decode()
   new=(ROOT/path).read_text(encoding='utf-8')
   def tags(s):return [x.strip() for x in re.search(r'union '+union+r'\s*\{(.*?)\}',s,re.S)[1].split(',')]
   a,b=tags(old),tags(new)
   self.assertEqual(a,b[:len(a)],path)
   self.assertEqual(len(b),len(set(b)),path)
 def test_api_is_official_snapshot(self):
  # read_text normalizes the line endings used by Windows Git checkouts.
  # Reverse only the reviewed video-only delta. Keep the old upstream digest
  # as the trust anchor rather than accepting a newly observed whole-file hash.
  path = ROOT / 'submodules/TelegramApi/swift_scheme.tl'
  normalized = official_baseline_from_video_only_schema(path.read_text(encoding='utf-8'))
  self.assertEqual(hashlib.sha256(normalized.encode('utf-8')).hexdigest(), OFFICIAL_SCHEMA_SHA256)
 def test_api_video_snapshot_rejects_unreviewed_changes(self):
  schema = (ROOT / 'submodules/TelegramApi/swift_scheme.tl').read_text(encoding='utf-8')
  original = official_baseline_from_video_only_schema(schema)
  # Each mutation is synthetic; no checkout or production file is modified.
  mutations = {
   'old snapshot alone omits reviewed additions': original,
   'legacy alias removed': schema.replace(LEGACY_VIDEO_ALIAS + '\n', '', 1),
   'legacy wire id changed': schema.replace('documentAttributeVideoLegacy#43c57c48','documentAttributeVideoLegacy#43c57c49',1),
   'legacy wire field changed': schema.replace(LEGACY_VIDEO_ALIAS, LEGACY_VIDEO_ALIAS.replace('duration:double','duration:int'),1),
   'new wire id changed': schema.replace('documentAttributeVideo#34b22519','documentAttributeVideo#34b22518',1),
   'new metadata flag changed': schema.replace('display_metadata:flags.6?VideoMessageDisplayMetadata','display_metadata:flags.7?VideoMessageDisplayMetadata',1),
   'metadata field type changed': schema.replace('pts:long data:VideoMessageTrackEventData','pts:int data:VideoMessageTrackEventData',1),
   'support constructor omitted': schema.replace('videoMessageShapeHeart#db716a17 = VideoMessageShape;\n','',1),
   'new constructor duplicated': schema.replace(VIDEO_ATTRIBUTE_HUNK, VIDEO_ATTRIBUTE_HUNK + OFFICIAL_NEW_VIDEO + '\n',1),
   'entire attribute hunk duplicated': schema.replace(VIDEO_ATTRIBUTE_HUNK, VIDEO_ATTRIBUTE_HUNK * 2,1),
   'support block duplicated': schema.replace(OFFICIAL_VIDEO_SUPPORT, OFFICIAL_VIDEO_SUPPORT * 2,1),
   'support block moved': OFFICIAL_VIDEO_SUPPORT + schema.replace(OFFICIAL_VIDEO_SUPPORT,'',1),
   'attribute hunk reversed': schema.replace(VIDEO_ATTRIBUTE_HUNK, OFFICIAL_NEW_VIDEO + '\n' + LEGACY_VIDEO_ALIAS + '\n',1),
   'unrelated constructor changed': schema.replace('boolTrue#997275b5 = Bool;','boolTrue#997275b6 = Bool;',1),
   'unrelated function changed': schema.replace('invokeAfterMsg#cb9f372d','invokeAfterMsg#cb9f372e',1),
   'unreviewed newer update added': schema.replace(FUNCTIONS_BOUNDARY, 'updateDeleteMessagesUpTo#a1e909fc flags:# peer:Peer top_msg_id:flags.0?int max_id:int pts:int pts_count:int = Update;\n\n' + FUNCTIONS_BOUNDARY,1),
   'other non-video bytes changed': '// unrelated change\n' + schema,
  }
  for label, candidate in mutations.items():
   with self.subTest(label=label):
    self.assertNotEqual(candidate, schema, 'negative control did not change input')
    with self.assertRaises(ValueError):
     official_baseline_from_video_only_schema(candidate)
 def test_api_video_snapshot_preserves_windows_line_endings(self):
  schema = (ROOT / 'submodules/TelegramApi/swift_scheme.tl').read_text(encoding='utf-8')
  with tempfile.TemporaryDirectory() as d:
   path = pathlib.Path(d) / 'schema.tl'
   path.write_bytes(schema.replace('\n','\r\n').encode('utf-8'))
   self.assertEqual(official_baseline_from_video_only_schema(path.read_text(encoding='utf-8')),
                    official_baseline_from_video_only_schema(schema))
 def test_api_video_snapshot_preserves_negotiated_layer(self):
  layer = (ROOT / 'submodules/TelegramCore/Sources/State/Serialization.swift').read_text(encoding='utf-8')
  self.assertEqual(re.findall(r'^\s*public func currentLayer\(\) -> UInt \{\s*return (\d+)\s*\}', layer, re.M), ['236'])
 def test_proxy_codable_roundtrip(self):
  compiler=shutil.which('swiftc')
  if not compiler:self.skipTest('Swift compiler unavailable; codec execution still requires CI')
  s=(ROOT/'submodules/TelegramCore/Sources/SyncCore/SyncCore_ProxySettings.swift').read_text(encoding='utf-8')
  enum=s[s.index('public enum ProxyServerConnection:'):s.index('\npublic struct ProxyServerSettings:')]
  key='''struct StringCodingKey: CodingKey, ExpressibleByStringLiteral {
 var stringValue: String; var intValue: Int? { nil }
 init(stringValue: String) { self.stringValue = stringValue }
 init?(intValue: Int) { return nil }
 init(stringLiteral value: String) { self.stringValue = value }
}
'''
  fixtures='''
func decode(_ json: String) throws -> ProxyServerConnection { try JSONDecoder().decode(ProxyServerConnection.self, from: Data(json.utf8)) }
func expect(_ json: String, _ expected: ProxyServerConnection) throws {
 let actual = try decode(json)
 precondition(actual == expected)
}
let secret = Data([1, 2, 3])
try expect(#"{"_t":3,"secret":"AQID"}"#, .vless(secret: secret))
try expect(#"{"_t":2,"secret":"AQID"}"#, .web(secret: secret))
try expect(#"{"_t":3,"secret":"AQID","path":"relay"}"#, .web(secret: secret, path: "relay"))
try expect(#"{"_t":4,"secret":"AQID","path":"relay"}"#, .web(secret: secret, path: "relay"))
for value in [ProxyServerConnection.vless(secret: secret), .web(secret: secret), .web(secret: secret, path: "relay"), .mtp(secret: secret), .socks5(username: "u", password: "p")] {
 let data = try JSONEncoder().encode(value)
 let decoded = try JSONDecoder().decode(ProxyServerConnection.self, from: data)
 precondition(decoded == value)
 let tag = (try JSONSerialization.jsonObject(with: data) as! [String: Any])["_t"] as! Int
 switch value { case .vless: precondition(tag == 3); case let .web(_, path): precondition(tag == (path.isEmpty ? 2 : 4)); default: break }
}
print("PASS legacy VLESS and official Web proxy codec migrations")
'''
  with tempfile.TemporaryDirectory() as d:
   p=pathlib.Path(d);(p/'main.swift').write_text('import Foundation\n'+key+enum+fixtures,encoding='utf-8')
   subprocess.run([compiler,str(p/'main.swift'),'-o',str(p/'fixture')],check=True)
   subprocess.run([str(p/'fixture')],check=True)
if __name__=='__main__':unittest.main()
