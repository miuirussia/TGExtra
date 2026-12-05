#!/usr/bin/env python3
"""Generate UUID-pinned runtime hooks and relocatable entry adapters from reviewed 13.5 IPAs.

Official declarations: TelegramCore/DeleteMessages.swift, Postbox/Postbox.swift,
AccountContext/PresentationCallManager.swift. The call entry is independently
identified from PresentationCallManagerImpl's protocol witness, then checked by
its complete relocation-independent function fingerprint.
"""
import argparse
import json
from pathlib import Path
import struct
import sys
import zipfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'Tools/RustBridge'))
from macho import MachO, signed
from payloads import ipatch_payload
from package_ipatch import document

CALLS = {'telegram': (0x2953854, '8fa23e3423fae6e2f2fc6086d8a3c5ff1edd00033f92a78a8a09fbaedb033f18'),
         'swiftgram': (0x29f1e7c, 'e4e6b5ed96a0dfc8801838d2f6b533a8d9e0af41940dde18c28fedf74840c517')}
ENTRIES = {'telegram': {'core': 0x6d1da4, 'postbox': 0x197be8, 'global': 0x198d74},
           'swiftgram': {'core': 0x6daa6c, 'postbox': 0x196d24, 'global': 0x197f84}}
SYMBOLS = {'core': '_$s12TelegramCore24_internal_deleteMessages11transaction8mediaBox3ids0D5Media37manualAddMessageThreadStatsDifferencey7Postbox11TransactionC_AH0jH0CSayAH0M2IdVGSbyAH0mN3KeyV_S2itcSgtF',
           'global': '_$s7Postbox11TransactionC27deleteMessagesWithGlobalIds_12forEachMediaySays5Int32VG_yAA0J0_pcSgtF',
           'postbox': '_$s7Postbox11TransactionC14deleteMessages_12forEachMediaySayAA9MessageIdVG_yAA0G0_pcSgtF'}
NAMES = {'call': 'TelegramUIFramework', 'core': 'TelegramCoreFramework', 'postbox': 'PostboxFramework', 'global': 'PostboxFramework'}
PROFILE = ROOT / 'Patches/notification-calls-v1'
REPLAYS = {'telegram': (0x47f2c0, 0x47f460, 0x47f6ec), 'swiftgram': (0x48aeb0, 0x48b050, 0x48b2dc)}
REPLAY_HASHES = ('486c24cf6b3510bec20f9fb62a098697de9d6ab34c623cfdbd930a656a199a09',
                 '27ea39ed6225154b3930d81b28677de93c41b94d5d70b460c7a34f23d678877e',
                 'ae0afbb1ef7e759ab388760e3671f004ce81b3aeb99d27a04b0084ae68b43aa4')

GATES = {
'call': '''#include <stdint.h>
typedef struct { uint64_t ns, peer, tag; } Result;
typedef Result __attribute__((swiftcall)) (*Request)(void *, void *, uint32_t, int64_t, _Bool, _Bool, void * __attribute__((swift_context)));
__attribute__((visibility("hidden"))) extern Result __attribute__((swiftcall)) Original(void *, void *, uint32_t, int64_t, _Bool, _Bool, void * __attribute__((swift_context)));
__attribute__((visibility("hidden"))) extern void *dlsym(void *, const char *);
Result __attribute__((swiftcall)) Gate(void *context, void *witness, uint32_t ns, int64_t peer, _Bool video, _Bool end, void *manager __attribute__((swift_context))) {
    _Bool (*confirm)(void *, void *, uint32_t, int64_t, _Bool, _Bool, void *, void *) = dlsym((void *)-2, "TGExtraConfirmOutgoingCall");
    if (confirm && confirm(context, witness, ns, peer, video, end, manager, (void *)Original)) return (Result){0, 0, 0x10000};
    return Original(context, witness, ns, peer, video, end, manager);
}
''',
'core': '''#include <stdint.h>
__attribute__((visibility("hidden"))) extern void __attribute__((swiftcall)) Original(void *, void *, void *, _Bool, void *, void *);
__attribute__((visibility("hidden"))) extern void *dlsym(void *, const char *);
void __attribute__((swiftcall)) Gate(void *tx, void *media, void *ids, _Bool remove, void *each, void *context) {
    void (*callback)(void *, void *, void *, _Bool, void *, void *, void *) = dlsym((void *)-2, "TGExtraNotificationDeleteMessages");
    if (callback) callback(tx, media, ids, remove, each, context, (void *)Original);
    else Original(tx, media, ids, remove, each, context);
}
''',
'postbox': '''#include <stdint.h>
__attribute__((visibility("hidden"))) extern void __attribute__((swiftcall)) Original(void *, void *, void *, void * __attribute__((swift_context)));
__attribute__((visibility("hidden"))) extern void *dlsym(void *, const char *);
void __attribute__((swiftcall)) Gate(void *ids, void *each, void *context, void *tx __attribute__((swift_context))) {
    void (*callback)(void *, void *, void *, void *, void *) = dlsym((void *)-2, "TGExtraNotificationPostboxDelete");
    if (callback) callback(tx, ids, each, context, (void *)Original);
    else Original(ids, each, context, tx);
}
'''
}


def exports(b):
 p=32;region=None;base=0
 for i in range(struct.unpack_from('<I',b,16)[0]):
  cmd,l=struct.unpack_from('<II',b,p)
  if cmd==0x80000033:region=struct.unpack_from('<II',b,p+8)
  if cmd==0x80000022 and region is None:region=struct.unpack_from('<II',b,p+40)
  if cmd==0x19 and b[p+8:p+14]==b'__TEXT':base=struct.unpack_from('<Q',b,p+24)[0]
  p+=l
 if not region:return {}
 off,size=region;t=b[off:off+size];result={}
 def leb(pos):
  n=0;s=0
  while True:
   v=t[pos];pos+=1;n|=(v&127)<<s;s+=7
   if not v&128:return n,pos
 def visit(pos,name):
  terminal,p=leb(pos);end=p+terminal
  if terminal:
   flags,q=leb(p)
   if not flags&8:
    addr,q=leb(q);result[name]=base+addr
  children=t[end];p=end+1
  for _ in range(children):
   z=t.index(0,p);edge=t[p:z].decode();child,p=leb(z+1);visit(child,name+edge)
 visit(0,'');return result

def postbox_call_profile(image):
    """Redirect Core's reviewed Postbox calls; keep the small Postbox image untouched.

    This also avoids a large global load-command reserve in Postbox when the
    shared call manager in TelegramUI is selected by the same iPatch package.
    """
    core = exports(image.data)[SYMBOLS['core']]
    start, end = image.function(core)
    matches = []
    for pc in range(start, end, 4):
        word = image.u32(image.offset(pc))
        if word & 0xfc000000 != 0x94000000:
            continue
        target = pc + signed(word & 0x3ffffff, 26) * 4
        try:
            binding = image.chained_import_stub(target)
        except ValueError:
            continue
        if binding['import'] == SYMBOLS['postbox']:
            matches.append((target, binding))
    if len(matches) != 1:
        raise ValueError('reviewed Core must call exactly one Postbox deletion import')
    target, binding = matches[0]
    anchors = [{'id': 'entry', 'find': {'import_stub': binding}},
               {'id': 'reviewed.core', 'find': {'symbol': {'name': SYMBOLS['core']}}},
               {'id': 'import.dlsym', 'find': {'import_stub': {'import': '_dlsym'}}}]
    fingerprint = image.portable_fingerprint(start, end)
    checks = [{'id': 'reviewed.core.abi', 'at': {'anchor': 'reviewed.core'},
               'assert': {'function': {'fingerprint': fingerprint}}}]
    edits = []
    address, offset, size = image.sections['__text']
    for instruction, opcode in [('bl', 0x94000000), ('b', 0x14000000)]:
        sites = [address + i * 4 for i, (word,) in enumerate(struct.iter_unpack('<I', image.data[offset:offset+size]))
                 if word & 0xfc000000 == opcode and address + i * 4 + signed(word & 0x3ffffff, 26) * 4 == target]
        if len(sites) != (19 if instruction == 'bl' else 2):
            raise ValueError('reviewed Core Postbox deletion call count changed')
        source = 'sites.' + instruction
        anchors.append({'id': source, 'count': len(sites), 'find': {'calls': {'to': 'entry', 'instruction': instruction}}})
        for index, site in enumerate(sites):
            name = instruction + '.' + str(index)
            anchors.append({'id': name, 'find': {'select': {'from': source, 'index': index}}})
            checks.append({'id': 'verify.' + name, 'at': {'anchor': name},
                           'assert': {'branch': {'to': 'entry', 'instruction': instruction}}})
            edits.append({'id': 'redirect.' + name, 'at': {'anchor': name},
                          'expect': {'bytes': image.data[image.offset(site):image.offset(site)+4].hex()},
                          'replace': {'bytes': struct.pack('<I', opcode).hex(),
                                      'relocations': [{'type': instruction, 'offset': 0, 'anchor': 'bridge.gate'}]}})
    source = PROFILE / 'payloads/postbox-gate.c'
    source.write_text(GATES['postbox'])
    code, relocations = ipatch_payload(source, 'bridge.gate', {'_Original': 'entry', '_dlsym': 'import.dlsym'})
    source.with_suffix('.bin').write_bytes(code)
    return {'id': 'postbox', 'search': {'roots': ['.'], 'max_candidates': 128, 'max_bytes': 1 << 30},
            'arch': 'arm64', 'header_reserve': 4096, 'anchors': anchors, 'checks': checks,
            'payloads': [{'id': 'bridge.gate', 'source': 'payloads/postbox-gate.bin', 'size': len(code),
                          'alignment': 4, 'permissions': 'rx', 'near': 'entry', 'max_distance': 134217724,
                          'relocations': relocations}], 'edits': edits}

def global_call_profile(image, client):
    pc = 0x47f32c if client == 'telegram' else 0x48af1c
    start, end = image.function(pc)
    fingerprint = image.portable_fingerprint(start, end)
    if end-start != 416 or fingerprint['sha256'] != '486c24cf6b3510bec20f9fb62a098697de9d6ab34c623cfdbd930a656a199a09':
        raise ValueError('unreviewed global deletion caller')
    word = image.u32(image.offset(pc))
    if word & 0xfc000000 != 0x94000000: raise ValueError('global deletion must be a reviewed BL')
    target = pc + signed(word & 0x3ffffff, 26) * 4
    binding = image.chained_import_stub(target)
    if binding['import'] != SYMBOLS['global']: raise ValueError('global deletion import ABI changed')
    anchors = [{'id': 'entry', 'find': {'import_stub': binding}},
               {'id': 'caller', 'find': {'function': {'fingerprint': fingerprint}}},
               {'id': 'site', 'count': 1, 'find': {'calls': {'to': 'entry', 'within': 'caller', 'instruction': 'bl'}}},
               {'id': 'import.dlsym', 'find': {'import_stub': {'import': '_dlsym'}}}]
    source = PROFILE / 'payloads/global-gate.c'
    source.write_text(GATES['postbox'].replace('TGExtraNotificationPostboxDelete', 'TGExtraNotificationGlobalDelete'))
    code, relocations = ipatch_payload(source, 'bridge.gate', {'_Original': 'entry', '_dlsym': 'import.dlsym'})
    source.with_suffix('.bin').write_bytes(code)
    return {'id': 'global', 'search': {'roots': ['.'], 'max_candidates': 128, 'max_bytes': 1 << 30},
        'arch': 'arm64', 'header_reserve': 4096, 'anchors': anchors,
        'checks': [{'id': 'reviewed.global.call', 'at': {'anchor': 'site'}, 'assert': {'branch': {'to': 'entry', 'instruction': 'bl'}}}],
        'payloads': [{'id': 'bridge.gate', 'source': 'payloads/global-gate.bin', 'size': len(code), 'alignment': 4,
            'permissions': 'rx', 'near': 'entry', 'max_distance': 134217724, 'relocations': relocations}],
        'edits': [{'id': 'global.adapter', 'at': {'anchor': 'site'}, 'expect': {'bytes': image.data[image.offset(pc):image.offset(pc)+4].hex()},
                  'replace': {'bytes': '00000094', 'relocations': [{'type': 'bl', 'offset': 0, 'anchor': 'bridge.gate'}]}}]}


def incoming_profiles(image, client):
    """ReplayContext's explicit/global/range deletions: incoming operations only.

    Official StateReplay.swift's operation switch is the sole caller of these
    methods. The complete bodies, native Array layout and stored transaction
    member are checked against both shipped 13.5 images; no shared/manual delete
    entry is selected. Filter before bookkeeping, resource deletion or callbacks.
    """
    binaries, runtime, gates = [], [], []
    text, offset, length = image.sections['__text']
    callers = {address: [] for address in REPLAYS[client]}
    for i, (word,) in enumerate(struct.iter_unpack('<I', image.data[offset:offset+length])):
        if word & 0x7c000000 != 0x14000000: continue
        pc = text + i * 4
        target = pc + signed(word & 0x3ffffff, 26) * 4
        if target in callers: callers[target].append((pc, word & 0xfc000000))
    dispatcher_hash = {'telegram': '85b74442a88f27d3d4d6134e87d9c5eead8009dbbaee14aa3db076b1fa1f5553',
                       'swiftgram': '82d6f94bf36b5f0c2342f55a3104c36695a65aee946b634ab01529e67c900b01'}[client]
    for index, address in enumerate(REPLAYS[client]):
        name = ('incoming-global', 'incoming-messages', 'incoming-range')[index]
        start, end = image.function(address)
        fingerprint = image.portable_fingerprint(start, end)
        if start != address or (end-start, fingerprint['sha256']) != ((416, 652, 364)[index], REPLAY_HASHES[index]):
            raise ValueError('unreviewed incoming replay ABI')
        sites = callers[address]
        if len(sites) != 1 or sites[0][1] != 0x94000000:
            raise ValueError('incoming replay must have exactly one reviewed BL caller')
        dispatcher = image.portable_fingerprint(*image.function(sites[0][0]))
        if (dispatcher['size'], dispatcher['sha256']) != (6292, dispatcher_hash):
            raise ValueError('incoming replay caller is not the reviewed operation dispatcher')
        prefix = image.data[image.offset(start):image.offset(start)+16]
        first = 0xd101c3ff if index == 2 else 0xd10283ff
        if struct.unpack_from('<I', prefix)[0] != first:
            raise ValueError('incoming replay prologue changed')
        # Array methods take storage in x0; range takes MessageId in x0/x1/x2.
        # The exact bodies load its Transaction from +0x40; no guessed offsets
        # are used by the runtime (Swift reflection reads the stored member).
        source = '''#include <stdint.h>
__attribute__((visibility("hidden"))) extern void __attribute__((swiftcall)) Original(void *, void * __attribute__((swift_context)));
__attribute__((visibility("hidden"))) extern void *dlsym(void *, const char *);
void __attribute__((swiftcall)) Gate(void *ids, void *replay __attribute__((swift_context))) {
    void (*callback)(void *, void *, _Bool, void *) = dlsym((void *)-2, "TGExtraIncomingReplayDelete");
    if (callback) callback(replay, ids, GLOBAL, (void *)Original);
    else Original(ids, replay);
}
'''.replace('GLOBAL', str(int(index == 0)))
        if index == 2:
            source = '''#include <stdint.h>
__attribute__((visibility("hidden"))) extern void __attribute__((swiftcall)) Original(uint32_t, int64_t, uint64_t, void * __attribute__((swift_context)));
__attribute__((visibility("hidden"))) extern void *dlsym(void *, const char *);
void __attribute__((swiftcall)) Gate(uint32_t ns, int64_t peer, uint64_t message, void *replay __attribute__((swift_context))) {
    void (*callback)(void *, uint32_t, int64_t, uint64_t, void *) = dlsym((void *)-2, "TGExtraIncomingReplayRange");
    if (callback) callback(replay, ns, peer, message, (void *)Original);
    else Original(ns, peer, message, replay);
}
'''
        trampoline = '__attribute__((visibility("hidden"))) extern void Rest(void);\n__attribute__((naked)) void Trampoline(void) { __asm__(".inst '+hex(first)+'\\nb _Rest\\n"); }\n'
        blocks = []
        for block, text, imports in [('gate', source, {'_Original': 'bridge.trampoline', '_dlsym': 'import.dlsym'}),
                                      ('trampoline', trampoline, {'_Rest': 'rest'})]:
            path = PROFILE / ('payloads/'+name+'-'+block+'.c')
            path.write_text(text)
            code, relocations = ipatch_payload(path, 'bridge.'+block, imports)
            path.with_suffix('.bin').write_bytes(code)
            blocks.append({'id': 'bridge.'+block, 'source': 'payloads/'+name+'-'+block+'.bin', 'size': len(code),
                'alignment': 4, 'permissions': 'rx', 'near': 'entry', 'max_distance': 134217724, 'relocations': relocations})
            if block == 'gate':
                mask = bytearray(b'\xff'*len(code))
                for relocation in relocations:
                    offset = relocation['offset']
                    if relocation['type'] in ('b', 'bl'): struct.pack_into('<I', mask, offset, 0xfc000000)
                    elif relocation['type'] == 'adrp_add': struct.pack_into('<II', mask, offset, 0x9f00001f, 0xffc003ff)
                    else: raise ValueError('unknown incoming gate relocation')
                gates.append((code, bytes(mask)))
        binaries.append({'id': name, 'search': {'roots': ['.'], 'max_candidates': 128, 'max_bytes': 1 << 30},
            'arch': 'arm64', 'header_reserve': 4096,
            'anchors': [{'id': 'entry', 'find': {'function': {'fingerprint': fingerprint}}},
                {'id': 'rest', 'find': {'select': {'from': 'entry', 'index': 0}}, 'offset_bytes': 4},
                {'id': 'dispatcher', 'find': {'function': {'fingerprint': dispatcher}}},
                {'id': 'incoming.call', 'count': 1, 'find': {'calls': {'to': 'entry', 'within': 'dispatcher', 'instruction': 'bl'}}},
                {'id': 'import.dlsym', 'find': {'import_stub': {'import': '_dlsym'}}}],
            'checks': [{'id': 'incoming.replay.abi', 'at': {'anchor': 'entry'}, 'assert': {'function': {'fingerprint': fingerprint}}},
                {'id': 'incoming.only', 'at': {'anchor': 'incoming.call'}, 'assert': {'branch': {'to': 'entry', 'instruction': 'bl'}}}],
            'payloads': blocks, 'edits': [{'id': 'incoming.replay.adapter', 'at': {'anchor': 'entry'},
                'expect': {'bytes': prefix[:4].hex()}, 'replace': {'bytes': '00000014',
                    'relocations': [{'type': 'b', 'offset': 0, 'anchor': 'bridge.gate'}]}}]})
        runtime.append((4+index, image.uuid, address, prefix, 0))
    return binaries, runtime, gates

def generate(telegram, swiftgram):
    profiles, variants, incoming_gates = [], [], []
    for client, ipa in [('telegram', telegram), ('swiftgram', swiftgram)]:
        binaries = []
        with zipfile.ZipFile(ipa) as archive:
            for feature, name in enumerate(('call', 'core', 'postbox', 'global')):
                image_name = NAMES[name]
                member = next(n for n in archive.namelist() if n.endswith('/'+image_name+'.framework/'+image_name))
                image = MachO(archive.read(member))
                address = CALLS[client][0] if name == 'call' else ENTRIES[client][name]
                start, end = image.function(address)
                if start != address: raise ValueError('reviewed entry must start a function')
                fingerprint = image.portable_fingerprint(start, end)
                expected = {'global': (124, 'ba119ff05eecb97508f3026c7041aa31cba7c18d399e40e9746e65dc69cff994'), 'core': (508, 'bbc84e2f0228859d61b682fb45fea5257c80cc4e42e0dabf8faf92436ef2205d'), 'postbox': (12, 'aca9d059964d7769bcf4756074244235509922828fd16370b8bc0e5bb80e8a4f')}
                if name in expected and (end-start, fingerprint['sha256']) != expected[name]: raise ValueError('unreviewed Postbox deletion ABI')
                if name in SYMBOLS and exports(image.data).get(SYMBOLS[name]) != address:
                    raise ValueError('reviewed exported ABI entry moved')
                if name == 'call' and (end-start != 1820 or fingerprint['sha256'] != CALLS[client][1]):
                    raise ValueError('unreviewed call manager ABI')
                prefix = image.data[image.offset(address):image.offset(address)+16]
                operation = 0
                runtime_address, runtime_prefix = address, prefix
                if name == 'postbox':
                    from macho import page_address
                    first, add, branch = struct.unpack_from('<III', prefix)
                    operation = page_address(address, first) + ((add >> 10) & 4095)
                    runtime_address = address + 8 + signed(branch & 0x3ffffff, 26) * 4
                    body_start, body_end = image.function(runtime_address)
                    body_fingerprint = image.portable_fingerprint(body_start, body_end)
                    if body_end-body_start != 76 or body_fingerprint['sha256'] != '71c5ba4333bbd3566cc510a152d9e71a97f33086d181fa78808549a0bb1dd01b':
                        raise ValueError('unreviewed Postbox delegate ABI')
                    runtime_prefix = image.data[image.offset(runtime_address):image.offset(runtime_address)+16]
                profiles.append((feature, image.uuid, runtime_address, runtime_prefix, operation))
                if name == 'postbox':
                    core_member = next(n for n in archive.namelist() if n.endswith('/TelegramCoreFramework.framework/TelegramCoreFramework'))
                    binaries.append(postbox_call_profile(MachO(archive.read(core_member))))
                    continue
                if name == 'global':
                    core_member = next(n for n in archive.namelist() if n.endswith('/TelegramCoreFramework.framework/TelegramCoreFramework'))
                    binaries.append(global_call_profile(MachO(archive.read(core_member)), client))
                    continue
                entry_find = {'symbol': {'name': SYMBOLS[name]}} if name in SYMBOLS else {'function': {'fingerprint': fingerprint}}
                anchors = [{'id': 'entry', 'find': entry_find},
                           {'id': 'import.dlsym', 'find': {'import_stub': {'import': '_dlsym'}}}]
                first, = struct.unpack_from('<I', prefix)
                expected = 0xd10203ff if name == 'call' else 0xaa1e03e6
                if first != expected: raise ValueError('reviewed prologue changed')
                anchors.append({'id': 'rest', 'find': {'select': {'from': 'entry', 'index': 0}}, 'offset_bytes': 4})
                trampoline = '__attribute__((visibility("hidden"))) extern void Rest(void);\n__attribute__((naked)) void Trampoline(void) { __asm__(".inst '+hex(first)+'\\nb _Rest\\n"); }\n'
                mappings = {'_Rest': 'rest'}
                blocks = []
                for block, source, imports in [('gate', GATES[name], {'_Original': 'bridge.trampoline', '_dlsym': 'import.dlsym'}),
                                                ('trampoline', trampoline, mappings)]:
                    filename = 'payloads/'+name+'-'+block+'.c'
                    (PROFILE/filename).write_text(source)
                    code, relocations = ipatch_payload(PROFILE/filename, 'bridge.'+block, imports)
                    (PROFILE/filename.replace('.c','.bin')).write_bytes(code)
                    blocks.append({'id': 'bridge.'+block, 'source': filename.replace('.c','.bin'), 'size': len(code),
                        'alignment': 4, 'permissions': 'rx', 'near': 'entry', 'max_distance': 134217724, 'relocations': relocations})
                binaries.append({'id': name, 'search': {'roots': ['.'], 'max_candidates': 128, 'max_bytes': 1 << 30},
                    'arch': 'arm64', 'header_reserve': 4096, 'anchors': anchors,
                    'checks': [{'id': 'reviewed.entry', 'at': {'anchor': 'entry'}, 'assert': {'function': {'fingerprint': fingerprint}}}],
                    'payloads': blocks, 'edits': [{'id': 'entry.adapter', 'at': {'anchor': 'entry'},
                        'expect': {'bytes': prefix[:4].hex()}, 'replace': {'bytes': '00000014',
                        'relocations': [{'type': 'b', 'offset': 0, 'anchor': 'bridge.gate'}]}}]})
            core_member = next(n for n in archive.namelist() if n.endswith('/TelegramCoreFramework.framework/TelegramCoreFramework'))
            incoming, hooks, gates = incoming_profiles(MachO(archive.read(core_member)), client)
            if incoming_gates and incoming_gates != gates: raise ValueError('incoming gate code differs between clients')
            incoming_gates = gates
            binaries.extend(incoming); profiles.extend(hooks)
        variants.append({'id': 'notification-calls-'+client+'-v1', 'description': 'Notification protection and call confirmation',
            'bundle_ids': ['ph.telegra.Telegraph' if client == 'telegram' else 'app.swiftgram.ios'], 'binaries': binaries})
    (PROFILE/'patch.json').write_text(json.dumps(document('Notification protection and call confirmation', variants), indent=2)+'\n')
    lines = ['// Generated from the reviewed Telegram/Swiftgram 13.5 packages. See Tools/prepare_notification_calls.py.',
             'typedef struct { int feature; unsigned char uuid[16]; unsigned long long address; unsigned char prefix[16]; unsigned long long operation; } TGEFeatureProfile;',
             'static const TGEFeatureProfile TGEFeatureProfiles[] = {']
    for feature, uuid, address, prefix, operation in profiles:
        array = lambda b: '{'+','.join('0x%02x'%x for x in b)+'}'
        lines.append('    {'+str(feature)+', '+array(uuid)+', '+hex(address)+', '+array(prefix)+', '+hex(operation)+'},')
    lines.append('};')
    (ROOT/'Sources/tgapi/NativeFeatureProfiles.h').write_text('\n'.join(lines)+'\n')
    lines = ['// Generated from the same reviewed incoming adapters; relocation bits alone are masked.',
             'typedef struct { unsigned long size; const unsigned char *bytes, *mask; } TGEIncomingGate;']
    array = lambda b: '{'+','.join('0x%02x'%x for x in b)+'}'
    for i, (code, mask) in enumerate(incoming_gates):
        lines += [f'static const unsigned char TGEIncomingCode{i}[] = '+array(code)+';',
                  f'static const unsigned char TGEIncomingMask{i}[] = '+array(mask)+';']
    lines += ['static const TGEIncomingGate TGEIncomingGates[] = {']
    for i, (code, _) in enumerate(incoming_gates): lines.append(f'    {{ {len(code)}, TGEIncomingCode{i}, TGEIncomingMask{i} }},')
    lines.append('};')
    header = '\n'.join(lines)+'\n'
    (ROOT/'Sources/tgapi/NativeIncomingProfiles.h').write_text(header)
    (PROFILE/'RuntimeIncomingPatterns.h').write_text(header)

if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--telegram', type=Path, required=True)
    parser.add_argument('--swiftgram', type=Path, required=True)
    args = parser.parse_args()
    generate(args.telegram, args.swiftgram)
