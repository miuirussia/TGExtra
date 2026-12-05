#!/usr/bin/env python3
from pathlib import Path
import subprocess
import tempfile
root = Path(__file__).resolve().parents[1]
with tempfile.TemporaryDirectory(prefix='tgextra-postbox-policy-') as tmp:
    tmp = Path(tmp)
    obj = tmp/'shared.o'
    subprocess.run(['clang','-fobjc-arc','-fblocks','-DTGEXTRA_EXTENSION_TESTING=1','-c',str(root/'Sources/tgapi/Extensions/SharedContainer.m'),'-o',str(obj)],check=True)
    binary = tmp/'tests'
    subprocess.run(['swiftc','-Onone',str(root/'Sources/tgapi/Extensions/NotificationPostbox.swift'),str(root/'Tests/notification_postbox.swift'),str(obj),'-Xlinker','-export_dynamic','-o',str(binary)],check=True)
    subprocess.run([str(binary),str(tmp/'group')],check=True)
    # Run the actual offline C gates and native runtime callbacks against Swift
    # Message/Peer objects and real native Array storage, including swiftself.
    objects=[obj]
    for name in ('core','postbox','global'):
        output=tmp/(name+'.o')
        subprocess.run(['clang','-O2','-DGate=TGE'+{'core':'Core','postbox':'Postbox','global':'Global'}[name]+'Gate',
            '-DOriginal=TGEOriginal'+{'core':'Core','postbox':'Postbox','global':'Global'}[name],'-c',
            str(root/f'Patches/notification-calls-v1/payloads/{name}-gate.c'),'-o',str(output)],check=True)
        objects.append(output)
    for name,source in [('adapter',root/'Tests/notification_native_adapter.m'),('native',root/'Sources/tgapi/Extensions/NotificationPostboxNative.m')]:
        output=tmp/(name+'.o')
        subprocess.run(['clang','-fobjc-arc','-fblocks','-DTGEXTRA_EXTENSION_TARGET=1','-DTGEXTRA_EXTENSION_TESTING=1','-c',str(source),'-o',str(output)],check=True)
        objects.append(output)
    source=(root/'Tests/notification_postbox.swift').read_text().replace('"TGExtraNotificationCopy','"TGETestCopy')
    source=source.replace('@main struct Tests {','@_silgen_name("TGETestRunAdapters") private func runAdapters(_ transaction: UnsafeRawPointer, _ ids: UnsafeRawPointer)\n@main struct Tests {')
    needle='assert(publish(settings as NSDictionary, nil))'
    source=source.replace(needle,needle+'\n    runAdapters(UnsafeRawPointer(Unmanaged.passUnretained(tx).toOpaque()), pointer)\n    drain { _ in true }',1)
    source=source.replace('@main struct Tests {',r'''private var resolvedGlobals: [MessageId] = []
@_cdecl("TGETestResolveGlobal") public func resolveGlobal(_ tx: UnsafeRawPointer, _ ids: UnsafeRawPointer) -> UnsafeMutableRawPointer {
    let pointer = unsafeBitCast(resolvedGlobals, to: UnsafeMutableRawPointer.self)
    typealias Retain = @convention(c) (UnsafeMutableRawPointer) -> UnsafeMutableRawPointer
    return unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "swift_retain"), to: Retain.self)(pointer)
}
@_silgen_name("TGETestRunGlobal") private func runGlobal(_ tx: UnsafeRawPointer, _ ids: UnsafeRawPointer)
@main struct Tests {''')
    source=source.replace('    drain { _ in true }',r'''    drain { _ in true }
    resolvedGlobals = Array(ids.prefix(2))
    let globalIds: [Int32] = [100, 101, 104]
    runGlobal(UnsafeRawPointer(Unmanaged.passUnretained(tx).toOpaque()), unsafeBitCast(globalIds, to: UnsafeRawPointer.self))
    withExtendedLifetime(globalIds) {}
    drain { record in
        let events=record["deletions"] as! [[String:Any]]
        assert(events.count==1 && events[0]["peer"] as? Int64 == -43)
        return true
    }
''',1)
    main=tmp/'native.swift';main.write_text(source)
    binary=tmp/'native-tests'
    subprocess.run(['swiftc','-Onone',str(root/'Sources/tgapi/Extensions/NotificationPostbox.swift'),str(main),*map(str,objects),'-Xlinker','-export_dynamic','-o',str(binary)],check=True)
    subprocess.run([str(binary),str(tmp/'native-group')],check=True)
