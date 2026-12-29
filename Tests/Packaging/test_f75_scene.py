"""Offline contract shared by the SceneKit and Filament views."""
import json
from pathlib import Path
import struct
import unittest

ROOT = Path(__file__).resolve().parents[2]
ASSETS = ROOT / 'Sources/AulaF75MaxDriver/Resources/F75'


class KeyboardSceneTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        blob = (ASSETS / 'F75Max.glb').read_bytes()
        magic, version, total, length, kind = struct.unpack_from('<5I', blob)
        if (magic, version, total, kind) != (0x46546C67, 2, len(blob), 0x4E4F534A):
            raise ValueError('Invalid F75 Max GLB')
        cls.model = json.loads(blob[20:20 + length])
        cls.binary = memoryview(blob)[28 + length:]

    def test_keyboard_parts(self):
        keys = self.model['extras']['keyIds']
        self.assertEqual(len(keys), 80)
        self.assertEqual(len(set(keys)), 80)
        self.assertEqual(len(self.model['nodes']), 351)
        for key in range(len(keys)):
            parts = [node['extras'] for node in self.model['nodes'] if node['extras']['key'] == key]
            self.assertCountEqual([p['role'] for p in parts], ['cap', 'lamp', 'legend', 'selection'])
            for p in parts:
                self.assertEqual(p['hidden'], p['role'] == 'selection')

    def test_float_geometry_and_maps(self):
        triangles = 0
        for node in self.model['nodes']:
            primitive = self.model['meshes'][node['mesh']]['primitives'][0]
            attributes = primitive['attributes']
            if 'grain' in node['extras']:
                self.assertIn('TEXCOORD_1', attributes)
            for name in ('POSITION', 'NORMAL'):
                self.assertEqual(self.model['accessors'][attributes[name]]['componentType'], 5126)
            triangles += self.model['accessors'][primitive['indices']]['count'] // 3
        self.assertEqual(triangles, 346272)
        self.assertEqual(len(self.model['images']), 3)
        for image in self.model['images']:
            start = self.model['bufferViews'][image['bufferView']]['byteOffset']
            self.assertEqual(self.binary[start:start+8], b'\x89PNG\r\n\x1a\n')

    def test_lcd_top_is_first_image_row(self):
        lcd, = [n for n in self.model['nodes'] if n['extras']['role'] == 'lcd']
        attrs = self.model['meshes'][lcd['mesh']]['primitives'][0]['attributes']
        def vectors(name, fmt):
            accessor = self.model['accessors'][attrs[name]]
            view = self.model['bufferViews'][accessor['bufferView']]
            start = view['byteOffset']
            return struct.iter_unpack(fmt, self.binary[start:start+view['byteLength']])
        for (_, y, _), (_, v) in zip(vectors('POSITION', '<3f'), vectors('TEXCOORD_0', '<2f')):
            self.assertAlmostEqual(v, .5 - y/1.06, places=5)
