"""Render only known placeholders, preserving nginx variables. No dependencies."""
import argparse
import ipaddress
import os
from pathlib import Path
import re

NAMES = ('API_DOMAIN', 'IMAGE_DOMAIN', 'API_CERT', 'API_KEY', 'IMAGE_CERT', 'IMAGE_KEY', 'CA_BUNDLE')


def render(text, values):
    for name in NAMES:
        value = values.get(name, '')
        if not value:
            raise ValueError(f'{name} is required')
        if name.endswith('_DOMAIN'):
            if len(value) > 253 or not re.fullmatch(r'[a-zA-Z0-9]+(?:[a-zA-Z0-9.-]*[a-zA-Z0-9])?', value):
                raise ValueError(f'{name}: invalid DNS name')
            if not all(re.fullmatch(r'[a-zA-Z0-9](?:[a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?', label) for label in value.split('.')):
                raise ValueError(f'{name}: invalid DNS label')
            try:
                ipaddress.ip_address(value)
            except ValueError:
                pass
            else:
                raise ValueError(f'{name}: use a DNS name, not an IP address')
        elif not re.fullmatch(r'/[A-Za-z0-9_./-]+', value) or '..' in value.split('/'):
            raise ValueError(f'{name}: use an absolute Linux path without spaces')
        text = text.replace('${' + name + '}', value)
    if values['API_DOMAIN'].lower() == values['IMAGE_DOMAIN'].lower():
        raise ValueError('API_DOMAIN and IMAGE_DOMAIN must differ')
    if re.search(r'\$\{[A-Z_]+\}', text):
        raise ValueError('Unresolved placeholder')
    return text


def self_test():
    template = Path(__file__).with_name('nginx.conf.template').read_text(encoding='utf-8')
    values = {name: '/etc/nginx/test.pem' for name in NAMES}
    values.update(API_DOMAIN='catalog.example.test', IMAGE_DOMAIN='images.example.test')
    result = render(template, values)
    assert '$request_body' in result and '$request_uri' in result
    assert '${' not in result
    assert 'proxy_pass https://api.bgm.tv;' in result
    assert 'proxy_pass https://lain.bgm.tv;' in result
    for name, invalid in [('API_DOMAIN', 'x;return 200'), ('API_DOMAIN', 'bad..test'),
                          ('IMAGE_CERT', '/etc/../secret'), ('API_KEY', '/tmp/a\n}'),
                          ('IMAGE_DOMAIN', 'catalog.example.test')]:
        try:
            render(template, {**values, name: invalid})
        except ValueError:
            continue
        raise AssertionError(f'Accepted unsafe value for {name}')
    print('PASS: renderer substitution, nginx-variable preservation, unsafe-value rejection')


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--self-test', action='store_true')
    parser.add_argument('--output', type=Path)
    args = parser.parse_args()
    if args.self_test:
        self_test()
    elif args.output:
        template = Path(__file__).with_name('nginx.conf.template').read_text(encoding='utf-8')
        args.output.write_text(render(template, os.environ), encoding='utf-8')
        print(f'Rendered {args.output}; run nginx -t before installing or reloading')
    else:
        parser.error('choose --self-test or --output FILE')
