import {Prisma} from '@prisma/client';

export const messageInclude = {
  attachments:true,
  receipts:{include:{user:{select:{privacySettings:{select:{readReceiptsEnabled:true}}}}}},
  replyTo:{select:{id:true,senderId:true,type:true,ciphertext:true,nonce:true,ephemeralPubKey:true,deletedForEveryoneAt:true,receipts:{select:{userId:true,deletedAt:true}}}}
} satisfies Prisma.MessageInclude;

type Row=Prisma.MessageGetPayload<{include:typeof messageInclude}>;
export function messageView(message:Row, viewerId?:string) {
  const {attachments, receipts,replyTo,...base}=message;
  const hidden=replyTo?.receipts.some(r=>r.userId===viewerId && r.deletedAt);
  return {...base,
    attachments:message.deletedForEveryoneAt?[]:(attachments??[]).map(({id,mimeType,sizeBytes,width,height,durationMs})=>({id,mimeType,sizeBytes:Number(sizeBytes),width,height,durationMs})),
    receipts:(receipts??[]).map(({messageId,userId,deliveredAt,readAt,user})=>({messageId,userId,deliveredAt,readAt:user?.privacySettings?.readReceiptsEnabled===false?null:readAt})),
    replyTo:replyTo&&!hidden?{id:replyTo.id,senderId:replyTo.senderId,type:replyTo.type,ciphertext:replyTo.ciphertext,nonce:replyTo.nonce,deletedForEveryoneAt:replyTo.deletedForEveryoneAt}:null
  };
}
