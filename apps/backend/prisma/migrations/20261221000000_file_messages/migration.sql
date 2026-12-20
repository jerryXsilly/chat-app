-- Additive: encrypted file attachments (documents, archives, audio...).
ALTER TYPE "MessageType" ADD VALUE IF NOT EXISTS 'FILE';
