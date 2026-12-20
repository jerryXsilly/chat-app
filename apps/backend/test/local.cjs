const {openLocal}=require('../scripts/local.cjs')
const fs=require('node:fs'), os=require('node:os'), path=require('node:path')
const folder=fs.mkdtempSync(path.join(os.tmpdir(),'vela-test-'))
const {randomBytes}=require('node:crypto')
const {randomUUID} = require('node:crypto')
const {readFileSync} = require('node:fs')
const {setTimeout: sleep} = require('node:timers/promises')
const {io} = require('socket.io-client')


const assert = require('node:assert/strict')
const sockets = []
let app, close, root, prisma
const deadline = setTimeout(()=>{console.error("Review timed out"); process.exit(2)},150000)
async function api(path, user, data, method, expected) {
  const result = await fetch(root+'/api/v1'+path,{
    method: method || (data ? 'POST':'GET'),
    headers:{'content-type':'application/json', ...(user ? {'authorization':'Bearer '+user.accessToken} : {})},
    body: data && JSON.stringify(data),
    signal: AbortSignal.timeout(6000)
  })
  const value = await result.json()
  if (expected === 'report') return {status:result.status,value}
  if (expected ? result.status !== expected : !result.ok) throw Error(path+' returned '+result.status+' '+value.message)
  return value
}
const recoveryCode=randomBytes(32).toString('base64url')
async function signup(name) {
const password=randomUUID()
const session=await api('/auth/signup',null,{recoveryCode,password,username:name,displayName:name,deviceName:'test',platform:'ANDROID'})
assert.equal(session.user.isVerified,false)
assert.equal((await api('/users/me',session)).id,session.user.id)
session.password=password
return session
}
async function upload(link, mime, length) {
 const res=await fetch(root+'/api/v1'+link,{method:'PUT',headers:{'Content-Type':mime},body:Buffer.alloc(length,88)})
 assert.ok(res.ok,'Upload failed '+res.status)
}
async function download(link,length){
 const response=await fetch(root+'/api/v1'+link)
 assert.deepEqual(Buffer.from(await response.arrayBuffer()),Buffer.alloc(length,88))
}
function once(socket,event,timeout=3000){
  return new Promise(resolve=>{
    const handle=setTimeout(()=>resolve(null),timeout)
    socket.once(event,data=>{clearTimeout(handle);resolve(data??true)})
  })
}
async function connect(user) {
  const client = io(root+'/realtime',{transports:['websocket'],auth:{token:user.accessToken},reconnection:false,forceNew:true})
  client.on('exception',e=>console.log('socket exception',e?.message))
  sockets.push(client)
  assert.ok(await once(client,'connect'))
  await sleep(200)
  assert.ok(client.connected)
  return client
}
async function ack(socket,event,data){
  try {return await socket.timeout(2500).emitWithAck(event,data)}
  catch(e){return {ok:false,error:e.message}}
}
async function main(){
  process.env.NODE_ENV='test'
  process.env.PORT='0'
  process.env.HOST='127.0.0.1'
  close=await openLocal(folder,true)
  const {bootstrap}=require('../dist/main')
  app=await bootstrap()
  root=await app.getUrl()
  prisma=app.get(require('../dist/prisma/prisma.service').PrismaService)
  const alice=await signup('reviewalice'), bob=await signup('reviewbob')
  const peer=(await api('/users/search?q=reviewbob',alice))[0]
  assert.equal(peer.userId,bob.user.id)
  const {id:conversationId}=await api('/conversations/direct',alice,{targetUserId:peer.userId})
  assert.equal((await api('/conversations/direct',bob,{targetUserId:alice.user.id})).id,conversationId)
  console.log('Two free signups, session checks, user search and direct conversation creation passed.')
  const a=await connect(alice), b=await connect(bob)
  const payload={conversationId,clientMsgId:randomUUID(),type:'TEXT',ciphertext:'test-fixture-ciphertext',nonce:'test-nonce'}
  const arrival=once(b,'message:new')
  const sent=await ack(a,'message:send',payload)
  console.log('Socket send acknowledged',sent?.ok, sent?.error||'')
  const replay=await api('/messages',alice,payload)
  const incoming=await arrival
  console.log('Peer received message',incoming?.id===replay.id,'REST retry matches socket response',replay.id===sent?.message?.id)
  assert.equal((await api('/conversations/'+conversationId+'/messages',bob)).items.length,1)
  assert.equal((await api('/conversations',bob))[0].unreadCount,1)
  assert.ok(sent.ok && incoming.id===replay.id && sent.message.id===replay.id)
  const readEvent=once(a,'message:read')
  const readAck=await ack(b,'message:read',{conversationId})
  assert.ok(readAck.ok && (await readEvent).messageIds.includes(replay.id))
  console.log('Unread count after read',(await api('/conversations',bob))[0].unreadCount)
  const ring=once(b,'call:incoming')
  const call=await ack(a,'call:initiate',{conversationId})
  const firstRing=await ring
  console.log('Incoming call delivered',call?.ok && firstRing?.callId===call.callId)
  assert.equal(firstRing.video,true,'calls are video calls unless the caller asks for voice')
  if (call?.ok) {
    await ack(a,'call:end',{callId:call.callId})
    console.log('Call history status',(await api('/calls/history',bob))[0]?.status,'notification type',(await api('/notifications',bob))[0]?.type)
  }
  const voiceRing=once(b,'call:incoming')
  // The missed-call notification of the previous call may still be in flight: wait for the ring alert.
  const voiceAlert=new Promise(resolve=>{
    const timer=setTimeout(()=>{b.off('notification:new',onAlert);resolve(null)},3000)
    function onAlert(n){if(n?.type!=='INCOMING_CALL')return;clearTimeout(timer);b.off('notification:new',onAlert);resolve(n)}
    b.on('notification:new',onAlert)
  })
  const call2=await ack(a,'call:initiate',{conversationId,video:false})
  assert.equal((await voiceRing)?.video,false)
  assert.equal((await voiceAlert)?.title,'Incoming voice call')
  const badKind=await ack(a,'call:initiate',{conversationId,video:'yes'})
  assert.equal(badKind.ok,false)
  if(call2?.ok){
    const callId=call2.callId
    const accepted=once(a,'call:accepted')
    await ack(b,'call:accept',{callId})
    assert.equal((await accepted)?.callId,callId)
    for(const [from,to,event,body] of [[a,b,'call:offer',{sdp:{type:'offer',sdp:'fixture'}}],[b,a,'call:answer',{sdp:{type:'answer',sdp:'fixture'}}],[a,b,'call:ice-candidate',{candidate:{candidate:'fixture'}}]]) {
      const received=once(to,event)
      from.emit(event,{callId,...body})
      assert.equal((await received)?.callId,callId)
    }
    await ack(b,'call:end',{callId})
    console.log('Call accept, SDP, ICE event relay and termination passed, status',(await api('/calls/history',alice))[0]?.status)
  }
  await api('/privacy',bob,{readReceiptsEnabled:false},'PATCH')
  const second=await api('/messages',alice,{...payload,clientMsgId:randomUUID(),replyToId:replay.id})
  assert.equal(second.replyTo.id,replay.id)
  const read2=once(a,'message:read',400)
  await ack(b,'message:read',{conversationId})
  const saved2=(await api('/conversations/'+conversationId+'/messages',alice)).items.find(m=>m.id===second.id)
  assert.equal(await read2,null)
  assert.equal(saved2.receipts[0].readAt,null)
  await api('/messages/'+second.id+'?scope=me',bob,undefined,'DELETE')
  const bobList = await api('/conversations',bob)
  const bobMessages = await api('/conversations/'+conversationId+'/messages',bob)
  console.log('Delete for me, message remains in thread:',bobMessages.items.some(m=>m.id===second.id),'last message preview still uses this message:',bobList[0].lastMessage?.id===second.id)
  assert.notEqual(bobList[0].lastMessage.id,second.id)
  assert.ok(!bobMessages.items.some(m=>m.id===second.id))
  const removed=once(b,'message:deleted')
  await api('/messages/'+second.id+'?scope=everyone',alice,undefined,'DELETE')
  assert.equal((await removed)?.messageId,second.id)
  const vaultItem=await api('/vault/items/presign-upload',alice,{mediaType:'IMAGE',sizeBytes:200})
  await upload(vaultItem.uploadUrl,'application/octet-stream',200)
  await api('/vault/recovery',alice,{recoveryEnvelope:'encrypted_test_fixture'})
  const vaultMeta=await api('/vault/items',alice,{id:randomUUID(),mediaType:'IMAGE',blobObjectKey:vaultItem.blobObjectKey,encryptedMetaBlob:'fixture',metaNonce:'embedded',blobSizeBytes:200})
  const listed=await api('/vault/sync',alice)
  assert.equal(listed.items[0].id,vaultMeta.id)
  assert.equal(listed.recoveryEnvelope,'encrypted_test_fixture')
  await download((await api('/vault/items/'+vaultMeta.id+'/presign-download',alice)).downloadUrl,200)
  await api('/vault/items/'+vaultMeta.id,alice,undefined,'DELETE')
  assert.equal((await api('/vault/sync',alice)).items.length,0)
  console.log('Vault metadata creation, listing, URL signing and deletion passed, local storage round trip verified.')
  const media=await api('/media/presign-upload',alice,{conversationId,mimeType:'image/jpeg',sizeBytes:1589,mediaKeyEncrypted:'fixture'})
  await upload(media.uploadUrl,'image/jpeg',1589)
  await api('/media/'+media.mediaId+'/complete',alice,{})
  const peerMedia=once(b,'message:new')
  const photo=await api('/messages',alice,{...payload,type:'IMAGE',clientMsgId:randomUUID(),attachmentIds:[media.mediaId]})
  assert.equal(photo.attachments[0].id,media.mediaId)
  assert.equal((await peerMedia).attachments[0].id,media.mediaId)
  await download((await api('/media/'+media.mediaId+'/presign-download',bob)).downloadUrl,1589)
  const stored=await prisma.mediaAttachment.findUnique({where:{id:media.mediaId}})
  console.log('Attachment associated with message in DB',stored.messageId===photo.id,'size type',typeof stored.sizeBytes)
  const history=await api('/conversations/'+conversationId+'/messages',bob,undefined,'GET','report')
  console.log('History status after media message',history.status,'attachment count',history.value.items?.[0]?.attachments?.length)
  assert.equal(history.status,200)
  assert.equal(history.value.items[0].attachments[0].sizeBytes,1589)

  // ---- realtime hardening: handshake auth, validation, server-only types
  assert.equal((await api('/health')).database,'ok')
  const bogus=io(root+'/realtime',{transports:['websocket'],auth:{token:'not-a-token'},reconnection:false,forceNew:true})
  sockets.push(bogus)
  assert.equal(await new Promise(r=>{bogus.once('connect_error',e=>r(e.message));bogus.once('connect',()=>r('connected'))}),'unauthorized')
  assert.deepEqual(await ack(a,'message:read',{conversationId:'x',extra:true}),{ok:false,error:'Invalid payload'})
  assert.equal((await ack(a,'message:send',{...payload,clientMsgId:randomUUID(),type:'SYSTEM'})).ok,false)
  console.log('Socket handshake auth, payload validation and SYSTEM-type rejection passed.')

  // ---- conversation detail + isolation
  const detail=await api('/conversations/'+conversationId,bob)
  assert.equal(detail.peer.userId,alice.user.id)
  const carol=await signup('reviewcarol')
  await api('/conversations/'+conversationId,carol,undefined,'GET',403)
  await api('/conversations/not-a-uuid',bob,undefined,'GET',400)

  // ---- REST read emits receipts; reader's other device syncs
  await api('/privacy',bob,{readReceiptsEnabled:true},'PATCH')
  const bob2=await api('/auth/login',null,{identifier:'reviewbob',password:bob.password,deviceName:'tablet',platform:'ANDROID'})
  const b2=await connect(bob2)
  const m3=await api('/messages',alice,{...payload,clientMsgId:randomUUID()})
  const restRead=once(a,'message:read'), readSync=once(b2,'conversation:read-sync')
  await api('/conversations/'+conversationId+'/read',bob,{})
  assert.ok((await restRead)?.messageIds.includes(m3.id))
  assert.equal((await readSync)?.conversationId,conversationId)
  console.log('REST read receipts and multi-device read sync passed.')

  // ---- offline delivery catch-up
  b.disconnect(); b2.disconnect()
  await sleep(300)
  const offline=await api('/messages',alice,{...payload,clientMsgId:randomUUID()})
  const seen=[]; a.on('message:delivered',d=>seen.push(d.messageId))
  const b3=await connect(bob)
  const all=await ack(b3,'message:delivered-all',{})
  await sleep(300)
  assert.ok(all.ok && all.count>=1 && seen.includes(offline.id))
  console.log('Delivered receipts for messages received while offline passed.')

  // ---- calls: multi-device ringing, busy detection, answered elsewhere
  const b4=await connect(bob2)
  const ringOne=once(b3,'call:incoming'), ringTwo=once(b4,'call:incoming')
  const c1=await ack(a,'call:initiate',{conversationId})
  assert.ok(c1.ok && (await ringOne) && (await ringTwo))
  const {id:carolConv}=await api('/conversations/direct',carol,{targetUserId:bob.user.id})
  const cs=await connect(carol)
  const busy=await ack(cs,'call:initiate',{conversationId:carolConv})
  assert.equal(busy.ok,false); assert.match(busy.error,/busy/i)
  const elsewhere=once(b4,'call:handled-elsewhere')
  assert.ok((await ack(b3,'call:accept',{callId:c1.callId})).ok)
  assert.equal((await elsewhere)?.action,'accepted')
  const ended=once(b3,'call:ended')
  await ack(a,'call:end',{callId:c1.callId})
  assert.ok(await ended)
  console.log('Multi-device ringing, busy detection and answered-elsewhere passed.')

  // ---- encrypted file message; delete for everyone removes the blob
  const fileMedia=await api('/media/presign-upload',alice,{conversationId,mimeType:'application/octet-stream',sizeBytes:300,mediaKeyEncrypted:'fixture'})
  await upload(fileMedia.uploadUrl,'application/octet-stream',300)
  await api('/media/'+fileMedia.mediaId+'/complete',alice,{})
  await api('/media/'+fileMedia.mediaId+'/complete',alice,{})
  await api('/messages',alice,{...payload,type:'IMAGE',clientMsgId:randomUUID(),attachmentIds:[fileMedia.mediaId]},'POST',400)
  const fileMsg=await api('/messages',alice,{...payload,type:'FILE',clientMsgId:randomUUID(),attachmentIds:[fileMedia.mediaId]})
  assert.equal(fileMsg.type,'FILE')
  const fileLink=(await api('/media/'+fileMedia.mediaId+'/presign-download',bob)).downloadUrl
  await download(fileLink,300)
  await api('/messages/'+fileMsg.id+'?scope=everyone',alice,undefined,'DELETE')
  await api('/media/'+fileMedia.mediaId+'/presign-download',bob,undefined,'GET',404)
  assert.equal((await fetch(root+'/api/v1'+fileLink)).status,404)
  console.log('Encrypted file message and blob removal on delete-for-everyone passed.')

  // ---- notification history
  await api('/conversations/'+conversationId+'/read',bob,{})
  await sleep(200)
  await api('/notifications/read-all',bob,{})
  assert.equal((await api('/notifications/unread-count',bob)).unread,0)
  console.log('Notification read-all and unread count passed.')

  // ---- profile photos
  const av=await api('/users/me/avatar-upload-url',alice,{mimeType:'image/png',sizeBytes:500})
  await api('/users/me',alice,{avatarObjectKey:av.objectKey},'PATCH',400)
  await upload(av.uploadUrl,'image/png',500)
  await api('/users/me',alice,{avatarObjectKey:av.objectKey},'PATCH')
  await download((await api('/users/'+alice.user.id+'/avatar',bob)).url,500)
  await api('/users/me',alice,{avatarObjectKey:'avatars/'+alice.user.id+'/x.png'},'PATCH',409)
  console.log('Profile photo upload, verification and signed download passed.')

  // ---- session revocation disconnects the revoked device live
  const revokedEvt=once(b4,'session:revoked')
  const tablet=(await api('/auth/sessions',bob)).find(s=>!s.isCurrent && s.deviceName==='tablet')
  await api('/auth/sessions/'+tablet.id,bob,undefined,'DELETE')
  assert.ok(await revokedEvt)
  await api('/users/me',bob2,undefined,'GET',401)
  console.log('Live session revocation passed.')

  // ---- chat identity reset (password required, peers told to refetch)
  const keyEvt=once(b3,'peer:key-changed')
  const newKey=randomBytes(32).toString('base64')
  await api('/users/me/identity-key/reset',alice,{password:'wrong-password',publicIdentityKey:newKey},'POST',401)
  await api('/users/me/identity-key/reset',alice,{password:alice.password,publicIdentityKey:newKey})
  assert.equal((await keyEvt)?.userId,alice.user.id)
  assert.equal((await api('/conversations/'+conversationId,bob)).peer.publicIdentityKey,newKey)
  console.log('Chat identity reset passed.')

  // ---- account deletion (password required; data removed; no new messages)
  const dave=await signup('reviewdave')
  const {id:daveConv}=await api('/conversations/direct',alice,{targetUserId:dave.user.id})
  await api('/users/me',dave,{password:'wrong-password'},'DELETE',401)
  await api('/users/me',dave,{password:dave.password},'DELETE')
  await api('/auth/login',null,{identifier:'reviewdave',password:dave.password,deviceName:'x',platform:'ANDROID'},'POST',401)
  await api('/messages',alice,{...payload,conversationId:daveConv,clientMsgId:randomUUID()},'POST',403)
  console.log('Account deletion with password confirmation passed.')

  const updated=await api('/auth/refresh',null,{refreshToken:alice.refreshToken})
  assert.ok(updated.refreshToken!==alice.refreshToken)
  await api('/auth/logout',updated,{},'POST')
  await api('/users/me',updated,undefined,'GET',401)
  const reset={username:'reviewalice',recoveryCode,newPassword:randomUUID()}
  await api('/auth/recovery/confirm',null,reset)
  await api('/auth/recovery/confirm',null,reset,'POST',401)
  await api('/auth/login',null,{identifier:reset.username,password:reset.newPassword,deviceName:'two',platform:'IOS'})
  console.log('Session rotation, HTTP logout, one-time recovery and password login passed.')
  for(const s of sockets) s.disconnect()
  sockets.length=0
  await sleep(300)
  await app.close(); app=null
  await close(); close=null
}

// Data written to a real (on-disk) local database survives a backend restart.
async function restartCheck(){
  const dir=fs.mkdtempSync(path.join(os.tmpdir(),'vela-test-'))
  try {
    const {bootstrap}=require('../dist/main')
    close=await openLocal(dir,false); app=await bootstrap(); root=await app.getUrl()
    const user=await signup('persistuser'), peer=await signup('persistpeer')
    const {id:cid}=await api('/conversations/direct',user,{targetUserId:peer.user.id})
    const msg=await api('/messages',user,{conversationId:cid,clientMsgId:randomUUID(),type:'TEXT',ciphertext:'persisted',nonce:'n'})
    await app.close(); app=null; await close(); close=null
    close=await openLocal(dir,false); app=await bootstrap(); root=await app.getUrl()
    const again=await api('/auth/login',null,{identifier:'persistuser',password:user.password,deviceName:'restart',platform:'ANDROID'})
    assert.equal((await api('/conversations/'+cid+'/messages',again)).items[0].id,msg.id)
    await api('/auth/refresh',null,{refreshToken:user.refreshToken})
    console.log('Accounts, messages and sessions persisted across a backend restart.')
    await app.close(); app=null; await close(); close=null
  } finally {
    if(path.basename(dir).startsWith('vela-test-'))fs.rmSync(dir,{recursive:true,force:true})
  }
}
main().then(restartCheck).catch(e=>{console.error(e.stack?.slice(0,1500)||e.message);process.exitCode=1}).finally(async()=>{
  for(const s of sockets) s.disconnect()
  await sleep(300)
  if(app) await app.close()
  if(close) await close()
  if(path.dirname(folder)===os.tmpdir()&&path.basename(folder).startsWith('vela-test-'))fs.rmSync(folder,{recursive:true,force:true})
  clearTimeout(deadline)
})
