import json,time,zlib,struct
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from pathlib import Path
width,height=480,120
raw=b''.join(b'\0'+b''.join(bytes((42,100,190)) if x<160 else bytes((70,155,80)) if x<320 else bytes((210,105,45)) for x in range(width)) for y in range(height))
def chunk(t,d):return struct.pack('>I',len(d))+t+d+struct.pack('>I',zlib.crc32(t+d)&0xffffffff)
png=b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',width,height,8,2,0,0,0))+chunk(b'IDAT',zlib.compress(raw))+chunk(b'IEND',b'')
Path('/tmp/monoclone-phone-image-fixture.png').write_bytes(png)
now=int(time.time()*1000)-301000
model={'id':'test','name':'Codex fixture','provider':'codex'}
chat={'id':'phone-repair-fixture82','title':'Phone repair checks','folder':'/tmp','model':model,'created':now,'updated':now,'working':False,'messages':[
{'id':'u','role':'user','text':'Show the Server screenshot.','created':now,'done':True,'systemPrompt':'Shared paid and cloud instructions. Read local instructions silently.'},
{'id':'a','role':'agent','text':'Test image from tool output:\n\n![Screenshot fixture](mc-image:'+'82'*16+'.png)','created':now,'done':False,'activities':[{'id':str(i),'title':'Run command '+str(i+1),'detail':'printf screenshot-check-'+str(i+1),'status':'completed','at':0} for i in range(3)]}]}
prefs={'enabled':[],'favorites':[],'folders':['/tmp'],'prompts':{'subscription':'SHARED PAID AND CLOUD PROMPT','cloud':'SHARED PAID AND CLOUD PROMPT','local':'LOCAL ONLY PROMPT'},'settings':{}}
class H(BaseHTTPRequestHandler):
 def log_message(self,*args):pass
 def do_GET(self):
  path=self.path.split('?')[0]
  if path.startswith('/api/images/file/'):
   Path('/tmp/monoclone-phone-image-requested82').write_text('downloaded')
   self.send_response(200);self.send_header('Content-Type','image/png');self.end_headers();self.wfile.write(png);return
  data={'/api/ping':{'ok':True,'authed':True},'/api/prefs':prefs,'/api/models':{'claude':[],'codex':[model],'ollama':[],'openrouter':[],'codexLevels':['low','medium']},'/api/usage':{},'/api/folders':{'mirrors':[]},'/api/slash':[], '/api/sessions':{'sessions':[{'id':chat['id'],'updated':now,'working':False}], 'now':now},'/api/sessions/'+chat['id']:chat}.get(path,{})
  self.send_response(200);self.send_header('Content-Type','application/json');self.end_headers();self.wfile.write(json.dumps(data).encode())
 def do_PUT(self):
  data=json.loads(self.rfile.read(int(self.headers.get('Content-Length',0))))
  if self.path=='/api/prefs':
   Path('/tmp/monoclone-phone-prefs-patches.jsonl').open('a').write(json.dumps(data)+'\n');prefs.update(data)
  self.send_response(200);self.send_header('Content-Type','application/json');self.end_headers();self.wfile.write(b'{"kept":"client"}')
if __name__ == '__main__':
 ThreadingHTTPServer(('127.0.0.1',18919),H).serve_forever()
