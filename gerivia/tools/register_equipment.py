#!/usr/bin/env python3
"""Generate native item registrations and lossless appearance variants from the catalog."""
import argparse
import base64
import copy
import hashlib
import json
from pathlib import Path
import shutil
import xml.etree.ElementTree as ET
from equipment_catalog import ROOT, validate
from gerivia_proto import fields, first, variant, patch_appearances

START = '\t<!-- GERIVIA EQUIPMENT GENERATED START -->'
END = '\t<!-- GERIVIA EQUIPMENT GENERATED END -->'
XML_KEYS = {'healthGain':'healthgain','manaGain':'managain','magicLevelPoints':'magiclevelpoints',
            'hitChance':'hitchance','skillFist':'skillfist','attack':'attack','defense':'defense','armor':'armor',
            'containerSize':'containersize','absorbPercentElements':'absorbpercentelements'}

def attribute(node, key, value):
    existing = next((x for x in node if x.get('key') == key), None)
    if existing is None: existing = ET.SubElement(node, 'attribute', key=key)
    existing.set('value', str(value))
    return existing

def item_definition(base, product):
    item = copy.deepcopy(base)
    item.set('id', str(product['registeredItemId'])); item.set('name',product['name']);item.tail=None
    for child in list(item):
        if child.get('key','').lower() in ('duration','stopduration','showduration','transformequipto','transformdeequipto','decayto','charges'):
            item.remove(child)
    attribute(item,'description','Permanent Gerivia equipment. Can be traded and sold.')
    attribute(item,'showAttributes',1)
    script = attribute(item,'script','moveevent;weapon' if product['category']=='weapons' else 'moveevent')
    if product['category']=='containers':
        # Mochila: sem nível para equipar (personagem que cai abaixo do 8 continua usando).
        for x in list(script):
            if x.get('key') in ('level','unproperly'): script.remove(x)
    else:
        attribute(script,'level',product['minLevelProposal'])
        attribute(script,'unproperly','false')
    if product['vocationRegistration']: attribute(script,'vocation',product['vocationRegistration'])
    else:
        for x in list(script):
            if x.get('key')=='vocation': script.remove(x)
    slot = {'backpack':'backpack','boots':'feet','shield':'shield','helmet':'head','hat':'head','legs':'legs','kilt':'legs','aol':'necklace'}.get(product['family'])
    if not slot: slot = 'hand' if product['category']=='weapons' else 'armor'
    attribute(script,'slot',slot)
    for key,value in product['statsProposal'].items():
        if key == 'tickMs':
            attribute(item,'healthticks',value);attribute(item,'manaticks',value)
        elif key in ('minDamage','maxDamage'):
            attribute(script,'fromDamage' if key=='minDamage' else 'toDamage',value)
        else: attribute(item,XML_KEYS[key],value)
    if 'manaCost' in product: attribute(script,'mana',product['manaCost'])
    ET.indent(item,space='\t',level=1)
    return '\t'+ET.tostring(item,encoding='unicode',short_empty_elements=True)

def generate(catalog, xml_text, appearances):
    definitions = {int(x.attrib['id']):x for x in ET.fromstring(xml_text) if 'id' in x.attrib}
    validate(catalog,definitions)
    objects = {first(value,1):value for number,wire,value,_ in fields(appearances) if number==1 and wire==2}
    variants, blocks = {}, []
    for product in catalog['products']:
        # appearanceReferenceItemId: base dos atributos e das flags; appearanceItemId: só os desenhos.
        item_id, base_id = product['registeredItemId'],product['appearanceReferenceItemId']
        look_id = product.get('appearanceItemId', base_id)
        if item_id in definitions and definitions[item_id].get('name') != product['name']:
            raise ValueError('item XML ID collision')
        if base_id not in objects or look_id not in objects: raise ValueError('missing source appearance')
        variants[item_id] = variant(objects[base_id],product,objects[look_id] if look_id != base_id else None)
        blocks.append(item_definition(definitions[base_id],product))
    clean_xml = xml_text
    if START in clean_xml:
        a,b=clean_xml.index(START),clean_xml.index(END)+len(END)
        if clean_xml[b:b+1]=='\n': b+=1
        clean_xml=clean_xml[:a]+clean_xml[b:]
    block=START+'\n'+'\n'.join(blocks)+'\n'+END+'\n'
    clean_xml=clean_xml.replace('</items>',block+'</items>')
    output=patch_appearances(appearances,variants)
    artifact={'schemaVersion':1,'sourceCatalogSha256':hashlib.sha256((ROOT/'gerivia/catalog/equipment.json').read_bytes()).hexdigest(),
              'appearanceSha256':hashlib.sha256(output).hexdigest(),
              'variants':[{'id':p['registeredItemId'],'sourceId':p.get('appearanceItemId',p['appearanceReferenceItemId']),
                  'name':p['name'],'data':base64.b64encode(variants[p['registeredItemId']]).decode()} for p in catalog['products']]}
    return clean_xml,output,artifact

def lua_value(value):
    if value is None: return 'nil'
    if value is True: return 'true'
    if value is False: return 'false'
    if isinstance(value,str): return json.dumps(value,ensure_ascii=False)
    if isinstance(value,(int,float)): return str(value)
    if isinstance(value,list): return '{'+','.join(lua_value(x) for x in value)+'}'
    return '{'+','.join('['+lua_value(k)+']='+lua_value(v) for k,v in value.items())+'}'

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--client',type=Path,help='export the small appearance manifest and lossless editor to the client repo')
    args=parser.parse_args()
    catalog=json.loads((ROOT/'gerivia/catalog/equipment.json').read_text())
    xml_path,appearance_path=ROOT/'data/items/items.xml',ROOT/'data/items/appearances.dat'
    xml_data,appearance_data,artifact=generate(catalog,xml_path.read_text(),appearance_path.read_bytes())
    xml_path.write_text(xml_data);appearance_path.write_bytes(appearance_data)
    runtime = {'enabled':catalog['purchaseEnabled'],'products':catalog['products'],
               'sourceHash':hashlib.sha256((ROOT/'gerivia/catalog/equipment.json').read_bytes()).hexdigest()}
    (ROOT/'data/scripts/lib/gerivia_equipment_catalog.lua').write_text(
        '-- Generated from gerivia/catalog/equipment.json; use gerivia/tools/register_equipment.py.\n'
        'Gerivia = Gerivia or {}\nGerivia.EquipmentCatalog = '+lua_value(runtime)+'\n')
    (ROOT/'gerivia/catalog/appearances.json').write_text(json.dumps(artifact,ensure_ascii=False,indent=2)+'\n')
    if args.client:
        target=args.client.resolve()
        (target/'catalog').mkdir(exist_ok=True)
        (target/'catalog/equipment-appearances.json').write_text(json.dumps(artifact,ensure_ascii=False,indent=2)+'\n')
        shutil.copyfile(ROOT/'gerivia/tools/gerivia_proto.py',target/'tools/gerivia_proto.py')
    print(f"{len(catalog['products'])} native items and appearances generated")

if __name__=='__main__': main()
