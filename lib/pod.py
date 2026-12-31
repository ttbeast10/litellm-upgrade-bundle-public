# Runs inside the LiteLLM pod. MODE and DATA are written above this line by common.sh.
import base64, json, os, re, sys, shlex, glob, urllib.request, urllib.error
from urllib.parse import urlsplit, urlunsplit, unquote, quote
from concurrent.futures import ThreadPoolExecutor
data = base64.b64decode(DATA).decode(); E = os.environ
def cmdline():
    for p in glob.glob('/proc/[0-9]*/cmdline'):
        try: a = open(p).read().split('\0')
        except OSError: continue
        if any('litellm' in x for x in a) and any(x.startswith(('--config', '--port')) for x in a): return a
    return []
A = ' '.join(cmdline()).split()
def arg(n): return next((A[i + 1] for i, x in enumerate(A[:-1]) if x == n), None) or next((x.split('=', 1)[1] for x in A if x.startswith(n + '=')), None)
CONF = arg('--config') or arg('-c') or E.get('CONFIG_FILE_PATH'); PORT = arg('--port') or E.get('PORT') or '4000'
cfg = {}
if CONF and os.path.exists(CONF):
    import yaml; cfg = yaml.safe_load(open(CONF)) or {}
G = cfg.get('general_settings') or {}
def res(v): return E.get(v.split('/', 1)[1]) if isinstance(v, str) and v.startswith('os.environ/') else v
MK = res(G.get('master_key')) or E.get('LITELLM_MASTER_KEY') or ''
def dburl():
    u = res(G.get('database_url')) or E.get('DATABASE_URL')
    if not u and E.get('DATABASE_HOST'):
        u = 'postgresql://%s:%s@%s/%s' % (quote(E.get('DATABASE_USERNAME') or E.get('DATABASE_USER', ''), safe=''), quote(E.get('DATABASE_PASSWORD', ''), safe=''), E['DATABASE_HOST'] + (':' + E['DATABASE_PORT'] if E.get('DATABASE_PORT') else ''), E.get('DATABASE_NAME', ''))
    return u or ''
U = urlsplit(dburl()); DB = U.path.strip('/')
OUT = ('cache', 'cache_params', 'callbacks', 'success_callback', 'failure_callback', 'service_callback', 'audit_log_callbacks', 'alerting', 'alerting_args', 'alert_types', 'alert_to_webhook_url', 'coordination_redis', 'redis_host', 'redis_port', 'redis_password', 'redis_url', 'database_url')

def facts():
    from importlib.metadata import version
    lit = G.get('database_url'); fb = [k for s in ('litellm_settings', 'router_settings') for k in ('fallbacks', 'context_window_fallbacks', 'content_policy_fallbacks') for f in ((cfg.get(s) or {}).get(k) or []) if isinstance(f, dict) and any(isinstance(v, str) for v in f.values())]
    red = [k for k in ('REDIS_HOST', 'REDIS_URL', 'REDIS_CLUSTER_NODES', 'REDIS_SENTINEL_NODES') if E.get(k)] + [k for s in ('litellm_settings', 'router_settings', 'general_settings') for k in ('cache', 'redis_host', 'redis_url', 'coordination_redis') if (cfg.get(s) or {}).get(k)]
    d = dict(F_VERSION=version('litellm'), F_MKLEN=len(MK), F_MKWEAK=int(MK in ('', 'sk-1234')), F_SALT=int(bool(E.get('LITELLM_SALT_KEY'))), F_DB=DB, F_DBUSER=unquote(U.username or ''), F_DBHOST=U.hostname or '',
             F_DBLIT=int(bool(lit) and lit != 'os.environ/DATABASE_URL'), F_NOMIG=int(str(E.get('DISABLE_SCHEMA_UPDATE', '')).lower() == 'true'), F_REPLICA=int(bool(E.get('DATABASE_URL_READ_REPLICA'))), F_REDIS=' '.join(red), F_FALLBACK=' '.join(sorted(set(fb))), F_CONFMODELS=len(cfg.get('model_list') or []))
    for k, v in d.items(): print(f'{k}={shlex.quote(str(v))}')
def pgenv():
    for k, v in dict(PGUSER=unquote(U.username or ''), PGPASSWORD=unquote(U.password or ''), DB=DB).items(): print(f'export {k}={shlex.quote(v)}')
def newurl(): sys.stdout.write(urlunsplit(U._replace(path='/' + data.strip())))

def call(m, path, body=None, tok=None, t=90):
    r = urllib.request.Request(f'http://127.0.0.1:{PORT}{path}', method=m, data=None if body is None else json.dumps(body).encode(), headers={'content-type': 'application/json', **({'Authorization': 'Bearer ' + tok} if tok else {})})
    try: x = urllib.request.urlopen(r, timeout=t); c, b = x.status, x.read().decode()
    except urllib.error.HTTPError as e: c, b = e.code, e.read().decode()
    except Exception as e: return 0, type(e).__name__
    try: return c, json.loads(b)
    except ValueError: return c, b
def msg(b):
    if isinstance(b, dict) and b.get('choices'): return 'answer: ' + str(b['choices'][0].get('message', {}).get('content'))[:60].replace('\n', ' ')
    e = b.get('error', b.get('detail', b)) if isinstance(b, dict) else b
    e = e.get('message', e.get('error', e)) if isinstance(e, dict) else e
    return re.sub(r'sk-[\w.-]+', 'sk-...', str(e))[:110].replace('\n', ' ')
def ask(name, mode, tok):
    if mode == 'embedding': return call('POST', '/v1/embeddings', {'model': name, 'input': 'hi'}, tok)
    return call('POST', '/v1/chat/completions', {'model': name, 'messages': [{'role': 'user', 'content': 'hi'}], 'max_tokens': 16}, tok)
def models():
    o, p = {}, 1
    while True:
        c, j = call('GET', f'/v2/model/info?page={p}&size=100', tok=MK)
        if c != 200: return o
        for m in j.get('data', []): o.setdefault(m['model_name'], m.get('model_info') or {})
        if p >= (j.get('total_pages') or 1): return o
        p += 1
def checks():
    key, model, user, pw = (data.split('\n') + [''] * 4)[:4]
    def line(n, c, b=''): print(n, c, msg(b) if b != '' else '', sep='\t', flush=True)
    c, b = call('POST', '/v2/login', {'username': E.get('UI_USERNAME', 'admin'), 'password': E.get('UI_PASSWORD') or MK}); line('admin login', c, b if c != 200 else '')
    if user: c, b = call('POST', '/v2/login', {'username': user, 'password': pw}); line('regular user login', c, b if c != 200 else '')
    c, b = call('POST', '/v2/login', {'username': user or 'admin', 'password': 'wrong-on-purpose'}); line('login with a wrong password', c)
    M = models(); line('number of models', len(M))
    if key and model:
        c, b = ask(model, M.get(model, {}).get('mode'), key); line(f'your API key, model {model}', c, b)
        if M.get(model) and not M[model].get('db_model'): print('CONFIG_MODEL', file=sys.stderr)
    c, b = ask(model or next(iter(M), 'x'), None, 'sk-wrong-on-purpose'); line('a wrong API key', c)
    todo = [(n, i.get('mode')) for n, i in sorted(M.items()) if i.get('db_model') and i.get('mode') in (None, 'chat', 'embedding')]
    with ThreadPoolExecutor(6) as ex:
        for (n, _), (c, b) in zip(todo, ex.map(lambda t: ask(t[0], t[1], MK), todo)): line(f'DB model {n}', c, b)
    for t, p, f in (('number of keys', '/key/list?size=1', 'total_count'), ('number of teams', '/team/list', None), ('number of users', '/user/list?page_size=1', 'total')):
        c, j = call('GET', p, tok=MK); line(t, (j.get(f) if f else len(j)) if c == 200 else c)

def container(d, c): return next(x for x in d['spec']['template']['spec']['containers'] if x['name'] == c)
def patches():  # back.json = today's template. up.json = the change. finish.json = the probes again.
    a = json.loads(data); d = a['deploy']; c = container(d, a['container']); i = d['spec']['template']['spec']['containers'].index(c)
    e = [{'name': 'DATABASE_URL', 'value': None, 'valueFrom': {'configMapKeyRef': None, 'secretKeyRef': {'name': a['secret'], 'key': 'DATABASE_URL'}}}] + env_up()
    up = {'spec': {'template': {'spec': {'containers': [{'name': c['name'], 'image': a['image'], 'env': e, 'livenessProbe': None, 'startupProbe': None}]}}}}
    print(json.dumps([{'op': 'replace', 'path': '/spec/template', 'value': d['spec']['template']}])); print(json.dumps(up))
    print(json.dumps([{'op': 'add', 'path': f'/spec/template/spec/containers/{i}/{p}', 'value': c[p]} for p in ('livenessProbe', 'startupProbe') if c.get(p)]))
def env_up():
    e = {'LITELLM_PRISMA_MIGRATE_DEPLOY_TIMEOUT': '14400'}
    if E.get('DISABLE_SCHEMA_UPDATE'): e['DISABLE_SCHEMA_UPDATE'] = 'false'
    if E.get('DATABASE_URL_READ_REPLICA'): e['DATABASE_URL_READ_REPLICA'] = ''
    if MK in ('', 'sk-1234'): e['LITELLM_DANGEROUSLY_PERMIT_WEAK_OR_UNSET_MASTER_KEY'] = 'true'
    return [{'name': k, 'value': v, 'valueFrom': None} for k, v in e.items()]
def refs():
    a = json.loads(data); p = a['deploy']['spec']['template']['spec']; c = container(a['deploy'], a['container']); o = set()
    for x in c.get('envFrom', []):
        for t, f in (('secret', 'secretRef'), ('configmap', 'configMapRef')):
            if x.get(f): o.add(f"{t}/{x[f]['name']}")
    for x in c.get('env', []):
        for t, f in (('secret', 'secretKeyRef'), ('configmap', 'configMapKeyRef')):
            if (x.get('valueFrom') or {}).get(f): o.add(f"{t}/{x['valueFrom'][f]['name']}")
    for v in p.get('volumes', []):
        if v.get('secret'): o.add('secret/' + v['secret']['secretName'])
        if v.get('configMap'): o.add('configmap/' + v['configMap']['name'])
        for y in (v.get('projected') or {}).get('sources', []):
            if y.get('secret'): o.add('secret/' + y['secret']['name'])
            if y.get('configMap'): o.add('configmap/' + y['configMap']['name'])
    for x in p.get('imagePullSecrets', []): o.add('secret/' + x['name'])
    if p.get('serviceAccountName'): o.add('serviceaccount/' + p['serviceAccountName'])
    print(' '.join(sorted(o)))
def staging():
    a = json.loads(data); d = a['deploy']; ns = a['ns']; p = d['spec']['template']['spec']; c = container(d, a['container']); objs = a['objs']; objs = objs['items'] if objs.get('kind') == 'List' else [objs] if objs else []
    out, pulls = [], list(p.get('imagePullSecrets', []))
    for o in objs:
        if o['kind'] == 'ServiceAccount': pulls += o.get('imagePullSecrets', []); continue
        out.append({k: v for k, v in o.items() if k not in ('metadata', 'status')} | {'metadata': {'name': o['metadata']['name'], 'namespace': ns}})
    for o in a['pull']: out.append({'apiVersion': 'v1', 'kind': 'Secret', 'type': o['type'], 'data': o['data'], 'metadata': {'name': o['metadata']['name'], 'namespace': ns}})
    pg = a['pgpod']; pc = pg['spec']['containers'][0]; pw = base64.b16encode(os.urandom(16)).decode().lower(); L = {'app': 'litellm-staging'}; P = {'app': 'postgres-staging'}
    sec = lambda n, x: out.append({'apiVersion': 'v1', 'kind': 'Secret', 'metadata': {'name': n, 'namespace': ns}, 'stringData': x})
    dep = lambda n, l, spec, r: out.append({'apiVersion': 'apps/v1', 'kind': 'Deployment', 'metadata': {'name': n, 'namespace': ns}, 'spec': {'replicas': r, 'strategy': {'type': 'Recreate'}, 'selector': {'matchLabels': l}, 'template': {'metadata': {'labels': l}, 'spec': spec}}})
    svc = lambda n, l, q: out.append({'apiVersion': 'v1', 'kind': 'Service', 'metadata': {'name': n, 'namespace': ns}, 'spec': {'selector': l, 'ports': [{'port': q}]}})
    user = unquote(U.username or '')
    sec('staging-postgres', {'POSTGRES_USER': user, 'POSTGRES_PASSWORD': pw, 'POSTGRES_DB': DB, 'PGDATA': '/staging-data/pg'})
    sec('staging-db', {'DATABASE_URL': urlunsplit(U._replace(netloc=f"{quote(user, safe='')}:{pw}@postgres:5432"))})
    pull = {'imagePullSecrets': [dict(t) for t in {tuple(x.items()) for x in pulls + pg['spec'].get('imagePullSecrets', [])}]}
    dep('postgres', P, {**pull, **({'securityContext': pg['spec']['securityContext']} if pg['spec'].get('securityContext') else {}), 'containers': [{'name': 'postgres', 'image': pc['image'], **({'securityContext': pc['securityContext']} if pc.get('securityContext') else {}), 'envFrom': [{'secretRef': {'name': 'staging-postgres'}}], 'volumeMounts': [{'name': 'd', 'mountPath': '/staging-data'}]}], 'volumes': [{'name': 'd', 'emptyDir': {}}]}, 1)
    svc('postgres', P, 5432)
    drop = re.compile(r'^(DATABASE_|DIRECT_URL|REDIS_|DISABLE_SCHEMA_UPDATE|SLACK_WEBHOOK)')
    env = [x for x in c.get('env', []) if not drop.match(x['name'])] + [{'name': k, 'value': ''} for k in E if k.startswith('REDIS_') and E[k]]
    env += [{k: v for k, v in x.items() if v is not None} for x in env_up() if x['name'] != 'DATABASE_URL_READ_REPLICA'] + [{'name': 'DATABASE_URL', 'valueFrom': {'secretKeyRef': {'name': 'staging-db', 'key': 'DATABASE_URL'}}}]
    if E.get('DATABASE_URL_READ_REPLICA'): env.append({'name': 'DATABASE_URL_READ_REPLICA', 'value': ''})
    env = list({x['name']: x for x in env}.values())
    n = {k: v for k, v in c.items() if k not in ('livenessProbe', 'startupProbe', 'lifecycle')} | {'name': 'litellm', 'image': a['image'], 'env': env}
    vols = [v if not v.get('persistentVolumeClaim') else {'name': v['name'], 'emptyDir': {}} for v in p.get('volumes', []) if not v['name'].startswith('kube-api-access')]
    if cfg:  # the same config.yaml, without Redis, alerts and log sinks
        import yaml
        for s in ('litellm_settings', 'router_settings', 'general_settings'):
            if isinstance(cfg.get(s), dict): cfg[s] = {k: v for k, v in cfg[s].items() if k not in OUT}
        files = {}
        for f in os.listdir(os.path.dirname(CONF) or '.'):
            q = os.path.join(os.path.dirname(CONF) or '.', f)
            if f.endswith(('.py', '.yaml', '.yml', '.json')) and os.path.isfile(q) and os.path.getsize(q) < 200000 and not (os.path.dirname(CONF) or '.').rstrip('/') in ('', '/app', '.'): files[f] = open(q).read()
        files[os.path.basename(CONF)] = yaml.safe_dump(cfg, allow_unicode=True, sort_keys=False)
        sec('staging-config', files); vols.append({'name': 'staging-config', 'secret': {'secretName': 'staging-config'}}); n['volumeMounts'] = n.get('volumeMounts', []) + [{'name': 'staging-config', 'mountPath': '/staging-config'}]
        for f in ('command', 'args'):
            if n.get(f): n[f] = [x.replace(CONF, '/staging-config/' + os.path.basename(CONF)) for x in n[f]]
        env.append({'name': 'CONFIG_FILE_PATH', 'value': '/staging-config/' + os.path.basename(CONF)}) if E.get('CONFIG_FILE_PATH') else None
    keep = {k: v for k, v in p.items() if k in ('securityContext', 'nodeSelector', 'tolerations', 'dnsConfig', 'dnsPolicy', 'hostAliases')}
    keep['dnsConfig'] = {**(keep.get('dnsConfig') or {}), 'searches': [d['metadata']['namespace'] + '.svc.cluster.local'] + ((keep.get('dnsConfig') or {}).get('searches') or [])}  # models with a short service name still resolve
    dep('litellm', L, {**keep, **pull, 'containers': [n], 'volumes': vols, 'automountServiceAccountToken': False}, 0); svc('litellm', L, int(PORT))
    print(json.dumps({'apiVersion': 'v1', 'kind': 'List', 'items': out}))
dict(facts=facts, pgenv=pgenv, newurl=newurl, checks=checks, patches=patches, refs=refs, staging=staging)[MODE]()
