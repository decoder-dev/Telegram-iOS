"""Actual SwiftSignalKit, production extension receipt/projection/send helpers; OS, clock, peers and transport are synthetic. No live sends."""
import os, subprocess, tempfile
from pathlib import Path
r=Path(__file__).resolve().parents[2]
def source(path): return (r/path).read_text()
def cut(path,begin,end):
    s=source(path); a=s.index(begin);return s[a:s.index(end,a)]
kit=Path(os.getenv('SWIFT_SIGNAL_KIT_ROOT',r/'submodules/SSignalKit/SwiftSignalKit/Source'))
with tempfile.TemporaryDirectory(prefix='bananagram-share-host-') as tmp:
    d=Path(tmp)
    kitfiles=['Atomic','Bag','Disposable','Lock','Queue','Subscriber','Promise','Signal','Signal_Combine','Signal_Meta','Signal_Mapping','Signal_Single','Signal_SideEffects','Signal_Take','ForkInstrumentation']
    sc=lambda p,x,y:cut('submodules/'+p,x,y)
    src=source('Tests/Upstream13/SharePrivacyHostFixtures.swift')
    src=src.replace('// PRODUCTION_LOCK',source('submodules/AppLockState/Sources/AppLockState.swift').replace('import MonotonicTime',''))
    src=src.replace('// PRODUCTION_STORY',source('submodules/TelegramUIPreferences/Sources/ShareStoryHandoff.swift'))
    src=src.replace('// PRODUCTION_NOTIFY',source('submodules/Postbox/Sources/SharePresentationBoundary.swift').replace('import PostboxShareNotify',''))
    src=src.replace('// PRODUCTION_SEND',sc('TelegramCore/Sources/PendingMessages/StandaloneSendMessage.swift','func standaloneAuthorizedOperation','public func standaloneSendEnqueueMessages')+sc('ShareItems/Sources/ShareItems.swift','func authorizedShareRecipient','public func sentShareItems'))
    src=src.replace('// PRODUCTION_PROJECTION',sc('TelegramUI/Components/ShareScreen/Sources/ShareScreenState.swift','func sharePresentationProjection','// One selection'))
    src=src.replace('// PRODUCTION_EXPLICIT_DONE',sc('TelegramUI/Components/ShareExtensionContext/Sources/ShareExtensionContext.swift','private func requireExplicitShareDone','/// Process-local'))
    src=src.replace('// PRODUCTION_CANDIDATES',source('submodules/TelegramUIPreferences/Sources/ChatArchiveSettings.swift').split('public func shareArchiveCandidatePolicy(transaction:',1)[1]);src=src.replace('// CANDIDATE_PREFIX','public func shareArchiveCandidatePolicy(transaction:')
    (d/'main.swift').write_text(src)
    dispatch=(kit/'Signal_Dispatch.swift').read_text();(d/'Dispatch.swift').write_text(dispatch.split('public func deliverOn<T, E>(_ threadPool:',1)[0])
    subprocess.run([os.getenv('SWIFTC','swiftc'),'-swift-version','5','-suppress-warnings','-module-cache-path',str(d/'cache'),'-o',str(d/'test'),*(str(kit/(k+'.swift')) for k in kitfiles),str(d/'Dispatch.swift'),str(d/'main.swift')],check=True)
    subprocess.run([str(d/'test')],check=True)
