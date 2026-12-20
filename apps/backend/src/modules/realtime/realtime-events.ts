import { EventEmitter } from 'node:events';

/**
 * In-process events that REST services publish and the realtime gateway relays
 * to connected sockets. This keeps services independent of the gateway (no
 * circular module imports) while making REST and socket paths behave the same.
 */
export interface ConversationReadEvent {
  conversationId: string;
  readerId: string;
  messageIds: string[];
  readAt: Date;
}

export interface MessagesDeliveredEvent {
  userId: string;
  receipts: Array<{ messageId: string; conversationId: string; senderId: string; deliveredAt: Date }>;
}

export const realtimeEvents = new EventEmitter();
realtimeEvents.setMaxListeners(20);

export function publishConversationRead(event: ConversationReadEvent) {
  realtimeEvents.emit('conversation:read', event);
}

export function publishMessagesDelivered(event: MessagesDeliveredEvent) {
  if (event.receipts.length) realtimeEvents.emit('messages:delivered', event);
}

/** A user started a new chat identity key; conversation peers must refetch it. */
export function publishIdentityChanged(event: { userId: string }) {
  realtimeEvents.emit('identity:changed', event);
}
