"""Small lossless protobuf editor for the appearance schema in src/protobuf.

Only declared identity/market metadata fields change. Unknown fields and sprite
frame groups remain byte-for-byte intact. No protobuf runtime dependency.
"""
def read_varint(data, offset=0):
    value = 0
    for shift in range(0, 70, 7):
        if offset >= len(data): raise ValueError('truncated varint')
        byte = data[offset]; offset += 1
        value |= (byte & 127) << shift
        if not byte & 128: return value, offset
    raise ValueError('invalid varint')

def varint(value):
    if not isinstance(value, int) or value < 0: raise ValueError('unsigned integer required')
    out = bytearray()
    while value > 127:
        out.append((value & 127) | 128); value >>= 7
    out.append(value)
    return bytes(out)

def fields(data):
    offset = 0
    while offset < len(data):
        start = offset
        key, offset = read_varint(data, offset)
        number, wire = key >> 3, key & 7
        if not number: raise ValueError('invalid field number')
        if wire == 0: value, offset = read_varint(data, offset)
        elif wire == 2:
            length, offset = read_varint(data, offset)
            value = data[offset:offset+length]; offset += length
        elif wire in (1, 5):
            size = 8 if wire == 1 else 4
            value = data[offset:offset+size]; offset += size
        else: raise ValueError('unsupported wire type')
        if offset > len(data): raise ValueError('truncated field')
        yield number, wire, value, data[start:offset]

def field(number, value):
    if isinstance(value, int): return varint(number << 3) + varint(value)
    return varint((number << 3) | 2) + varint(len(value)) + value

def first(data, number, default=None):
    return next((value for n, _, value, _ in fields(data) if n == number), default)

def rewrite(data, replacements):
    out, written = [], set()
    for number, _, _, raw in fields(data):
        if number not in replacements: out.append(raw)
        elif number not in written:
            out.extend(replacements[number]); written.add(number)
    for number in sorted(replacements.keys() - written): out.extend(replacements[number])
    return b''.join(out)

def variant(source, product, look=None):
    # Appearance: id=1, frame_group=2, flags=3, name=4, description=5.
    # look: outra aparência só para os desenhos (frame groups); as flags continuam as do source.
    flags = first(source, 3)
    if flags is None: raise ValueError('appearance has no flags')
    market = first(flags, 36)
    if market is None: raise ValueError('equipment appearance has no market metadata')
    item_id = product['registeredItemId']
    market = rewrite(market, {2: [field(2, item_id)], 3: [field(3, item_id)],
        5: [field(5, v) for v in product['clientProfessions']],
        6: [] if product['category'] == 'containers' else [field(6, product['minLevelProposal'])]})
    # Remove NPC sale hints, transformation/expiry and cyclopedia aliases to the base item.
    flags = rewrite(flags, {36: [field(36, market)], 40: [], 41: [], 44: [],
                            53: [], 54: [], 55: [], 56: []})
    frames = {2: [raw for number, _, _, raw in fields(look) if number == 2]} if look is not None else {}
    return rewrite(source, {1: [field(1, item_id)], **frames, 3: [field(3, flags)],
        4: [field(4, product['name'].encode())],
        5: [field(5, b'Gerivia equipment. Permanent and tradable.')]})

def patch_appearances(source, variants):
    """Apply {id: encoded Appearance}, rejecting collisions and duplicates."""
    out, found = [], set()
    names = {key: first(value, 4) for key, value in variants.items()}
    for number, wire, value, raw in fields(source):
        if number == 1 and wire == 2:
            item_id = first(value, 1)
            if item_id in found: raise ValueError('duplicate appearance ID')
            found.add(item_id)
            if item_id in variants:
                if first(value, 4) != names[item_id]: raise ValueError('reserved appearance ID collision')
                continue
        out.append(raw)
    out.extend(field(1, variants[key]) for key in sorted(variants))
    return b''.join(out)
