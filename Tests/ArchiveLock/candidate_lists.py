"""Compile the unmodified production list gate/signals; Apple-only services are replaced with explicit synthetic fixtures."""
from pathlib import Path
import os, subprocess, tempfile
root = Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramUIPreferences/Sources/ChatArchiveSettings.swift').read_text()
gate = source[source.index('public struct ArchiveCandidateCard'):source.index('/// Peer IDs currently sitting', source.index('public final class ArchiveCandidateListGate'))]
kit = Path(os.environ.get('SWIFT_SIGNAL_KIT_ROOT',root / 'submodules/SSignalKit/SwiftSignalKit/Source'))
with tempfile.TemporaryDirectory(prefix='archive-candidate-host-') as tmp:
    tmp = Path(tmp)
    main = tmp/'main.swift'
    fixture = (root / 'Tests/ArchiveLock/CandidateListFixtures.swift').read_text()
    context_source = (root/'submodules/AccountContext/Sources/AccountContext.swift').read_text()
    route = context_source[context_source.index('public final class CallHistoryRouteAdmission {'):context_source.index('public extension CallHistoryRouteAdmission {\n    /// A scoped invite')]
    fixture = fixture.replace('// PRODUCTION_CALL_ROUTE',route)
    contacts = (root/'submodules/ContactListUI/Sources/ContactListNode.swift').read_text()
    raw_phone=contacts[contacts.index('struct ArchiveCandidateRawPhones:'):contacts.index('extension ArchiveCandidateRawPhones {')]
    fixture=fixture.replace('// PRODUCTION_RAW_PHONE',raw_phone)
    lookup_start = contacts.index('public final class ArchiveDeviceCandidateLookup')
    lookup = contacts[lookup_start:contacts.index('\n}',lookup_start)+2]
    fixture = fixture.replace('// PRODUCTION_LOOKUP',lookup.replace('public final class ArchiveDeviceCandidateLookup','final class ArchiveDeviceCandidateLookup'))
    cover = contacts[contacts.index('    public private(set) var archiveSelectionCovered'):contacts.index('    private let archiveGate: ArchiveCandidateListGate')]
    fixture = fixture.replace('// PRODUCTION_PARENT_COVER',cover)
    selection = contacts[contacts.index('public struct ContactListNodeGroupSelectionState'):contacts.index('public final class ContactListNode:')]
    fixture = fixture.replace('// PRODUCTION_SELECTION',selection)
    device = (root/'submodules/TelegramUI/Sources/DeviceContactDataManager.swift').read_text()
    batch = device[device.index('private func archiveCandidateContactBatch('):device.index('private protocol DeviceContactDataContext')]
    fixture = fixture.replace('// PRODUCTION_BATCH',batch)
    calls = (root/'submodules/CallListUI/Sources/CallListNodeEntries.swift').read_text()
    call_peers = calls[calls.index('struct ArchiveCallMessageIdentity:'):calls.index('func callListNodeEntriesForView(')]
    fixture = fixture.replace('// PRODUCTION_CALL_PEERS',call_peers)
    assert fixture.count('// PRODUCTION_GATE') == 1
    main.write_text(fixture.replace('// PRODUCTION_GATE',gate))
    # Only the actual queue dispatch overload used here. Other overloads depend on
    # Objective-C ThreadPool and are unrelated to this test; no signal operator is mocked.
    dispatch = (kit/'Signal_Dispatch.swift').read_text()
    (tmp / 'Dispatch.swift').write_text(dispatch[:dispatch.index('public func deliverOn<T, E>(_ threadPool:')])
    timing = (kit/'Signal_Timing.swift').read_text()
    timeout = timing[timing.index('public func timeout<'):]
    (tmp/'Timeout.swift').write_text(timeout[:timeout.index('\n}',timeout.index('return { signal in'))+2])
    source_files = ['Timer','ValuePipe','Atomic'  ,'Bag','Disposable','Lock','Queue','Subscriber','Promise','Signal','Signal_Combine','Signal_Meta','Signal_Mapping','Signal_Single','Signal_Take','ForkInstrumentation']
    subprocess.run([os.environ.get('SWIFTC','swiftc'),'-swift-version','5','-suppress-warnings','-module-cache-path',str(tmp/'module-cache'),'-o',str(tmp/'test'),*(str(kit/(x+'.swift')) for x in source_files),str(tmp/'Dispatch.swift'),str(tmp/'Timeout.swift'),str(main)], check=True)
    subprocess.run([str(tmp/'test')], check=True)
