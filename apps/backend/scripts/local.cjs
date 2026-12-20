// A single trusted workstation can run Vela without Docker or cloud credentials.
const fs = require('node:fs');
const path = require('node:path');
const {randomBytes}=require('node:crypto');
const {PGlite}=require('@electric-sql/pglite');
const {PGLiteSocketServer}=require('@electric-sql/pglite-socket');
const {networkInterfaces}=require('node:os');
process.chdir(path.join(__dirname,'..'));

async function openLocal(data, memory=false) {
  if(process.env.NODE_ENV==='production') throw Error('Use PostgreSQL and production configuration for production.');
  fs.mkdirSync(data,{recursive:true});
  const secrets=path.join(data,'secrets.json');
  if(!fs.existsSync(secrets)) fs.writeFileSync(secrets,JSON.stringify(Object.fromEntries(
    ['JWT_ACCESS_SECRET','JWT_REFRESH_SECRET','OTP_HMAC_SECRET'].map(k=>[k,randomBytes(48).toString('hex')])
  )),{flag:'wx',mode:0o600});
  Object.assign(process.env,JSON.parse(fs.readFileSync(secrets,'utf8')),{
    VELA_DATA:data, STORAGE_DRIVER:'local', TURN_URL:process.env.TURN_URL??'',
    OTP_PROVIDER:process.env.OTP_PROVIDER||'off'
  });
  const db=await PGlite.create(memory?undefined:path.join(data,'db'));
  await db.exec('CREATE TABLE IF NOT EXISTS _vela_migration (name text PRIMARY KEY)');
  for(const name of fs.readdirSync('prisma/migrations').sort()){
    const file=path.join('prisma/migrations',name,'migration.sql');
    if(!fs.existsSync(file)) continue;
    if((await db.query('SELECT name FROM _vela_migration WHERE name=$1',[name])).rows.length) continue;
    await db.transaction(async tx=>{
      await tx.exec(fs.readFileSync(file,'utf8'));
      await tx.query('INSERT INTO _vela_migration (name) VALUES ($1)',[name]);
    });
  }
  await db.exec("UPDATE user_profiles SET is_online = false WHERE is_online; UPDATE call_history SET status='FAILED',ended_at=now() WHERE status IN ('CONNECTED','RINGING')");
  // Allow brief socket overlap during Prisma pool rotation; QueryQueueManager still serializes PGlite queries.
  const server=new PGLiteSocketServer({db,host:'127.0.0.1',port:0,maxConnections:8});
  await server.start();
  process.env.DATABASE_URL='postgresql://postgres@'+server.getServerConn()+'/postgres?connection_limit=1&sslmode=disable';
  return async()=>{await server.stop();await db.close()};
}
module.exports={openLocal};
if(require.main===module) (async()=>{
  if(fs.existsSync('.env.local'))process.loadEnvFile('.env.local');
  const data=path.resolve(process.env.VELA_DATA||'.vela');
  const host=process.env.HOST||'127.0.0.1';
  const port=Number(process.env.PORT||3000);
  // Reserve the API port before opening the single-user data directory.
  const lock=require('node:net').createServer();
  await new Promise((resolve,reject)=>lock.once('error',reject).listen(port,host,resolve));
  const close=await openLocal(data);
  await new Promise(resolve=>lock.close(resolve));
  const {bootstrap}=require('../dist/main');
  const app=await bootstrap();
  console.log('Vela files: '+data);
  console.log('Android emulator: http://10.0.2.2:'+port+'    USB: http://127.0.0.1:'+port);
  if(host==='0.0.0.0')for(const nic of Object.values(networkInterfaces()).flat()){
    if(nic.family==='IPv4'&&!nic.internal)console.log('LAN: http://'+nic.address+':'+port)
  }
  let stopping=false;
  const stop=async()=>{if(stopping)return; stopping=true;await app.close();await close();process.exit(0)};
  if(process.env.VELA_TEST_SERVER==='1') process.stdin.on('data',stop);
  process.on('SIGINT',stop);process.on('SIGTERM',stop);
})().catch(err=>{console.error(err);process.exit(1)});
