"""Package only public web files and allowlisted backend source; never private runtime data."""
from pathlib import Path
import argparse,hashlib,json,zipfile,shutil
parser=argparse.ArgumentParser();parser.add_argument('--build',required=True,type=int);args=parser.parse_args()
root=Path(__file__).resolve().parent.parent
web=root/'build/web';version=json.loads((web/'version.json').read_text());assert version['build']==str(args.build),'Build web before packaging'
assert (web/'main.dart.js').stat().st_size>1000000
for p in (root/'api').glob('*.php'):shutil.copyfile(p,web/'api'/p.name)
out=root/'outputs/deploy';out.mkdir(parents=True,exist_ok=True);archive=out/f'Echelbee_build{args.build}_portal_backend.zip'
entries=[]
with zipfile.ZipFile(archive,'w',zipfile.ZIP_DEFLATED,6) as z:
 for p in web.rglob('*'):
  if p.is_file() and p.name!='.last_build_id':
   name='public_html/fsm-portal/'+p.relative_to(web).as_posix();z.write(p,name);entries.append(name)
 for p in (root/'milesweb-backend').iterdir():
  if p.is_file() and (p.suffix in ['.js','.cjs'] or p.name in ['package.json','package-lock.json']) and not p.name.endswith(('.test.js','.test.cjs')):
   name='fsm-backend/'+p.name;z.write(p,name);entries.append(name)
 z.write(root/'milesweb-backend/db/schema.sql','fsm-backend/db/schema.sql')
 z.write(root/'milesweb-backend/db/mysql-schema.sql','fsm-backend/db/mysql-schema.sql')
 z.write(root/'website/send_email.php','public_html/send_email.php')
 z.write(root/'website/echelbee-service-queue.php','public_html/wp-content/mu-plugins/echelbee-service-queue.php')
 z.write(root/'website/service-machine-form.js','public_html/wp-content/mu-plugins/echelbee-service-machine-form.js')
 z.write(root/'website/service-form-fields.html','public_html/service-form-fields.html')
 z.write(root/'website/update-service-form.php','public_html/update-service-form.php')
assert not any('/private/' in n or 'qa-private' in n or n.endswith('.env') for n in entries)
with zipfile.ZipFile(archive) as z:
 files=sum(1 for item in z.infolist() if not item.is_dir())
 names=[item.filename for item in z.infolist() if not item.is_dir()]
assert not any('/private/' in n or 'qa-private' in n or n.endswith('.env') for n in names)
result={'build':args.build,'version':version['version'],'archive':archive.name,'size':archive.stat().st_size,'sha256':hashlib.sha256(archive.read_bytes()).hexdigest(),'files':files}
(out/f'build{args.build}-bundle-manifest.json').write_text(json.dumps(result,indent=2)+'\n');print(json.dumps(result))
