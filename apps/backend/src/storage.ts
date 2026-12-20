import { GetObjectCommand, PutObjectCommand, HeadObjectCommand, S3Client, DeleteObjectCommand } from '@aws-sdk/client-s3';
import { getSignedUrl as signS3 } from '@aws-sdk/s3-request-presigner';
import { BadRequestException, Controller, ForbiddenException, Get, NotFoundException, Param, Put, Req, Res, StreamableFile } from '@nestjs/common';
import { JwtService } from '@nestjs/jwt';
import { randomBytes, randomUUID } from 'node:crypto';
import { createReadStream, createWriteStream } from 'node:fs';
import { link, mkdir, stat, unlink } from 'node:fs/promises';
import { dirname, resolve } from 'node:path';
import { pipeline } from 'node:stream/promises';
import type { Request, Response } from 'express';

// Local links are relative so the same server works over LAN, emulator or USB.
const tokens = new JwtService({ secret: randomBytes(32) });
const local = () => process.env.STORAGE_DRIVER === 'local';
const root = () => resolve(process.env.VELA_DATA || '.vela', 'objects');
function fileFor(key: string) {
  if (!/^(avatars|chat-media|vault-blobs)\/[\w-]+\/[\w-]+(?:\.[\w-]+)+$/.test(key)) throw new BadRequestException('Invalid object key');
  return resolve(root(), key);
}
interface Grant { key:string; method:string; size?:number; mime?:string }
export async function getSignedUrl(client:S3Client, command:GetObjectCommand|PutObjectCommand, options:{expiresIn:number}) {
  if (!local()) return signS3(client, command as PutObjectCommand, options);
  const key=command.input.Key!;
  fileFor(key);
  const grant:Grant=command instanceof PutObjectCommand ?
    {key,method:'PUT',size:command.input.ContentLength,mime:command.input.ContentType} : {key,method:'GET'};
  return '/objects/' + await tokens.signAsync(grant, options);
}
export async function checkStored(client:S3Client, bucket:string, key:string, size:number) {
  let actual;
  try {
    actual=local()? (await stat(fileFor(key))).size : (await client.send(new HeadObjectCommand({Bucket:bucket, Key:key}))).ContentLength;
  } catch { throw new BadRequestException('Upload not found'); }
  if(actual!==size) throw new BadRequestException('Upload size mismatch');
}
export async function assertStored(client:S3Client, bucket:string, key:string, maxBytes:number) {
  let actual;
  try {
    actual=local()? (await stat(fileFor(key))).size : (await client.send(new HeadObjectCommand({Bucket:bucket, Key:key}))).ContentLength;
  } catch { throw new BadRequestException('Upload not found'); }
  if(!actual||actual>maxBytes) throw new BadRequestException('Invalid upload size');
}
export async function removeStored(client:S3Client, bucket:string,key:string){
  if(local()){
    await unlink(fileFor(key)).catch((error)=>{if(error.code!=='ENOENT')throw error});
  } else await client.send(new DeleteObjectCommand({Bucket:bucket,Key:key}));
}
@Controller('objects')
export class ObjectsController {
  private verify(token:string,method:string) {
    if(!local()) throw new NotFoundException();
    try {
      const grant=tokens.verify<Grant>(token);
      if(grant.method===method) return grant;
    } catch {}
    throw new ForbiddenException('Invalid or expired transfer link');
  }
  @Put(':token')
  async put(@Param('token') token:string,@Req() req:Request) {
    const grant=this.verify(token,'PUT');
    const length=Number(req.headers['content-length']);
    if(!Number.isSafeInteger(length)||length<1||length>250*1024*1024|| (grant.size!==undefined && grant.size!==length) || (!grant.size && length>5000000) ||
       req.headers['content-type']?.split(';')[0]!==grant.mime) throw new BadRequestException('Invalid upload headers');
    const dest=fileFor(grant.key);
    await mkdir(dirname(dest),{recursive:true});
    const temp=dest+'.'+randomUUID()+'.part';
    try {
      await pipeline(req,createWriteStream(temp,{flags:'wx'}));
      if ((await stat(temp)).size!==length) throw new BadRequestException('Incomplete transfer');
      await link(temp,dest);
    } finally {await unlink(temp).catch(()=>{});}
    return {uploaded:true};
  }
  @Get(':token')
  async get(@Param('token') token:string,@Res({passthrough:true}) res:Response){
    const file=fileFor(this.verify(token,'GET').key);
    const info=await stat(file).catch(()=>null);
    if(!info) throw new NotFoundException();
    res.setHeader('Cache-Control','private, no-store');
    return new StreamableFile(createReadStream(file),{length:info.size,type:'application/octet-stream'});
  }
}
