import { EventEmitter } from 'node:events';
export const sessions = new EventEmitter();
export interface Revocation { userId:string;sessionId?:string;except?:string; }
export const revoke=(event:Revocation)=>sessions.emit('revoke',event);
