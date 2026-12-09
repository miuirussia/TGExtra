#!/usr/bin/env python3
"""Verify native entries in both real IPAs, payload recompilation and relocated trampolines."""
import json
from pathlib import Path
import struct
import sys
import zipfile
import subprocess
import tempfile
root=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(root/'Tools'));sys.path.insert(0,str(root/'Tools/RustBridge'))
from macho import MachO,signed,page_address
from payloads import ipatch_payload,link_payload
from prepare_notification_calls import exports
profile=root/'Patches/notification-calls-v1'
value=json.loads((profile/'patch.json').read_text())
REFERENCE_IPAS = {
    'Telegram': root/'packages/Telegram_v13.5.ipa',
    'Swiftgram': root/'packages/Swiftgram_v13.5.1.ipa',
}
for variant in value['components'][0]['variants']:
    client='Telegram' if 'telegram-v1' in variant['id'] else 'Swiftgram'
    ipa=REFERENCE_IPAS[client]
    if not ipa.exists():
        print('SKIP native IPA verification:',ipa.name);continue
    with zipfile.ZipFile(ipa) as archive:
        peer_image=MachO(archive.read(next(n for n in archive.namelist() if n.endswith('/PostboxFramework.framework/PostboxFramework'))))
        symbols=exports(peer_image.data)
        for symbol,size in [('_$s7Postbox9MessageIdVN',24),('_$s7Postbox6PeerIdVN',16)]:
            metadata=symbols[symbol]
            table=struct.unpack_from('<Q',peer_image.data,peer_image.offset(metadata-8))[0]&((1<<36)-1)
            assert struct.unpack_from('<QQ',peer_image.data,peer_image.offset(table)+64)==(size,size), 'Host value-witness layout changed'
        for binary in variant['binaries']:
            name='TelegramUIFramework' if binary['id']=='call' else 'TelegramCoreFramework'
            member=next(n for n in archive.namelist() if n.endswith('/'+name+'.framework/'+name))
            image=MachO(archive.read(member))
            if binary['id']=='global':
                binding=binary['anchors'][0]['find']['import_stub']
                fingerprint=binary['anchors'][1]['find']['function']['fingerprint']
                matches=[(a,b) for a,b in zip(image.starts,image.ends) if b-a==fingerprint['size'] and image.portable_fingerprint(a,b)==fingerprint]
                assert len(matches)==1
                targets=[]
                for pc in range(*matches[0],4):
                    word=image.u32(image.offset(pc))
                    if word&0xfc000000==0x94000000:
                        target=pc+signed(word&0x3ffffff,26)*4
                        try:
                            if image.chained_import_stub(target)==binding: targets.append((pc,target))
                        except ValueError: pass
                assert len(targets)==1
                site,entry=targets[0]
                block,=binary['payloads']
                code,relocations=ipatch_payload(profile/Path(block['source']).with_suffix('.c'),block['id'],{'_Original':'entry','_dlsym':'import.dlsym'})
                assert code==(profile/block['source']).read_bytes() and relocations==block['relocations']
                link_payload(code,relocations,entry-0x100000,{'entry':entry,'import.dlsym':image.imports()['_dlsym'],'bridge.gate':entry-0x100000})
                assert binary['edits'][0]['expect']['bytes']==image.data[image.offset(site):image.offset(site)+4].hex()
                print('PASS',client,'global-ID deletion caller, ABI and adapter')
                continue
            if binary['id']=='postbox':
                binding=binary['anchors'][0]['find']['import_stub']
                core=exports(image.data)[binary['anchors'][1]['find']['symbol']['name']]
                fingerprint=binary['checks'][0]['assert']['function']['fingerprint']
                assert image.portable_fingerprint(*image.function(core))==fingerprint
                targets=[]
                for pc in range(*image.function(core),4):
                    word=image.u32(image.offset(pc))
                    if word&0xfc000000==0x94000000:
                        target=pc+signed(word&0x3ffffff,26)*4
                        try:
                            if image.chained_import_stub(target)==binding: targets.append(target)
                        except ValueError: pass
                assert len(targets)==1
                entry=targets[0]
                addresses={'entry':entry,'import.dlsym':image.imports()['_dlsym'],'bridge.gate':entry-0x100000}
                block,=binary['payloads']
                code,relocations=ipatch_payload(profile/Path(block['source']).with_suffix('.c'),block['id'],{'_Original':'entry','_dlsym':'import.dlsym'})
                assert code==(profile/block['source']).read_bytes() and relocations==block['relocations'] and len(code)==block['size']
                link_payload(code,relocations,addresses['bridge.gate'],addresses)
                sites={a['id']:a for a in binary['anchors']}
                for edit in binary['edits']:
                    name=edit['at']['anchor']; source=sites[name]['find']['select']; instruction=name.split('.')[0]
                    opcode=0x94000000 if instruction=='bl' else 0x14000000
                    a,off,size=image.sections['__text']
                    hits=[a+i*4 for i,(w,) in enumerate(struct.iter_unpack('<I',image.data[off:off+size]))
                          if w&0xfc000000==opcode and a+i*4+signed(w&0x3ffffff,26)*4==entry]
                    assert len(hits)==sites[source['from']]['count']
                    at=hits[source['index']]
                    assert image.data[image.offset(at):image.offset(at)+4].hex()==edit['expect']['bytes']
                assert len(binary['edits'])==21
                print('PASS',client,'Core Postbox deletion import and all 21 BL/tail-call adapters')
                continue
            fingerprint=binary['checks'][0]['assert']['function']['fingerprint']
            finder=binary['anchors'][0]['find']
            if 'symbol' in finder:
                address=exports(image.data)[finder['symbol']['name']];matches=[image.function(address)]
                assert image.portable_fingerprint(*matches[0])==fingerprint
            else:
                matches=[(a,b) for a,b in zip(image.starts,image.ends) if b-a==fingerprint['size'] and image.portable_fingerprint(a,b)==fingerprint]
            assert len(matches)==1,(client,name,len(matches))
            entry,end=matches[0]
            if binary['id']=='call':
                uuid='{'+','.join('0x%02x'%x for x in image.uuid)+'}'
                runtime=(root/'Sources/tgapi/NativeFeatureProfiles.h').read_text()
                assert '{0, '+uuid+', '+hex(entry)+',' in runtime, 'Stale runtime call profile'
            addresses={'entry':entry,'import.dlsym':image.imports()['_dlsym'], 'bridge.gate':entry+0x100000,'bridge.trampoline':entry+0x101000,'rest':entry+4}
            for block in binary['payloads']:
                imports={'_Original':'bridge.trampoline','_dlsym':'import.dlsym'} if block['id']=='bridge.gate' else {'_Rest':'rest'}
                code,relocations=ipatch_payload(profile/Path(block['source']).with_suffix('.c'),block['id'],imports)
                assert code==(profile/block['source']).read_bytes()
                assert relocations==block['relocations'] and len(code)==block['size']
                linked=link_payload(code,relocations,addresses[block['id']],addresses)
                if block['id']=='bridge.trampoline':
                    words=struct.unpack('<'+'I'*(len(linked)//4),linked)
                    assert words[0]==image.u32(image.offset(entry))
                    at=addresses[block['id']]+4;assert at+signed(words[1]&0x3ffffff,26)*4==entry+4
            print('PASS',client,name,'reviewed native entry',hex(entry),'and compiled/linked adapters')
print('PASS native entry ABI: exact prologues, complete fingerprints, import stubs, preserved continuations and byte-identical C payloads')

with tempfile.TemporaryDirectory(prefix='tgextra-native-hook-gates-') as tmp:
    binary=Path(tmp)/'tests'
    subprocess.run(['clang','-O2','-Wall','-Werror','-Wno-unused-parameter',str(root/'Tests/native_feature_hooks.c'),'-o',str(binary)],check=True)
    subprocess.run([str(binary)],check=True)
    binary=Path(tmp)/'incoming-readiness'
    subprocess.run(['clang','-fobjc-arc','-fblocks','-O2','-Wall','-Werror','-Wno-unused-parameter',
        '-framework','Foundation',str(root/'Tests/incoming_native_availability.m'),'-o',str(binary)],check=True)
    subprocess.run([str(binary)],check=True)
