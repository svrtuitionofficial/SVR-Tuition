/**
 * Chat discipline utilities for SVR Tuition
 * Enforces time constraints, message limits, and moderation
 */

import { createClient } from '@/lib/supabase/client'
import { sanitizeMessage, containsSpamPatterns } from '@/lib/sanitize'

export interface ChatRestrictions {
  canSendMessage: boolean
  reason?: string
  chatStartTime: string
  chatEndTime: string
  currentTimeAllowed: boolean
  isGloballyEnabled: boolean
  maxMessageLength: number
}

export interface MessageValidation {
  valid: boolean
  error?: string
  sanitizedText?: string
}

// Default chat settings
const DEFAULT_SETTINGS = {
  globalChatEnabled: true,
  chatStartTime: '08:00',
  chatEndTime: '20:00',
  maxMessageLength: 2000,
  studentsCanInitiate: true,
}

/**
 * Check if chat is currently allowed based on time restrictions
 */
export function isChatTimeAllowed(startTime: string, endTime: string): boolean {
  const now = new Date()
  const currentTime = now.toTimeString().slice(0, 5) // HH:MM format
  
  return currentTime >= startTime && currentTime <= endTime
}

/**
 * Get chat restrictions for a user
 */
export async function getChatRestrictions(userId: string): Promise<ChatRestrictions> {
  const supabase = createClient()
  
  // Default restrictions
  const restrictions: ChatRestrictions = {
    canSendMessage: true,
    chatStartTime: DEFAULT_SETTINGS.chatStartTime,
    chatEndTime: DEFAULT_SETTINGS.chatEndTime,
    currentTimeAllowed: true,
    isGloballyEnabled: true,
    maxMessageLength: DEFAULT_SETTINGS.maxMessageLength,
  }

  try {
    // Get chat settings from database
    const { data: settings } = await supabase
      .from('chat_settings')
      .select('setting_key, setting_value')

    if (settings) {
      for (const setting of settings) {
        switch (setting.setting_key) {
          case 'global_chat_enabled':
            restrictions.isGloballyEnabled = setting.setting_value === 'true' || setting.setting_value === true
            break
          case 'chat_start_time':
            restrictions.chatStartTime = String(setting.setting_value).replace(/"/g, '')
            break
          case 'chat_end_time':
            restrictions.chatEndTime = String(setting.setting_value).replace(/"/g, '')
            break
          case 'max_message_length':
            restrictions.maxMessageLength = Number(setting.setting_value) || DEFAULT_SETTINGS.maxMessageLength
            break
        }
      }
    }

    // Check time restrictions
    restrictions.currentTimeAllowed = isChatTimeAllowed(
      restrictions.chatStartTime,
      restrictions.chatEndTime
    )

    // Check if globally enabled
    if (!restrictions.isGloballyEnabled) {
      restrictions.canSendMessage = false
      restrictions.reason = 'Chat is currently disabled by the administrator'
      return restrictions
    }

    // Check time window
    if (!restrictions.currentTimeAllowed) {
      restrictions.canSendMessage = false
      restrictions.reason = `Chat is only available from ${restrictions.chatStartTime} to ${restrictions.chatEndTime}`
      return restrictions
    }

    // Check if user is suspended or muted
    const { data: profile } = await supabase
      .from('profiles')
      .select('is_suspended, is_active')
      .eq('id', userId)
      .single()

    if (profile?.is_suspended) {
      restrictions.canSendMessage = false
      restrictions.reason = 'Your account is currently suspended'
      return restrictions
    }

    if (!profile?.is_active) {
      restrictions.canSendMessage = false
      restrictions.reason = 'Your account is not active'
      return restrictions
    }

    // Check payment lock status
    const { data: paymentProfile } = await supabase
      .from('profiles')
      .select('is_payment_locked')
      .eq('id', userId)
      .single()

    if (paymentProfile?.is_payment_locked) {
      restrictions.canSendMessage = false
      restrictions.reason = 'Chat access restricted due to pending payments'
      return restrictions
    }

  } catch (error) {
    console.error('Error getting chat restrictions:', error)
  }

  return restrictions
}

/**
 * Validate and sanitize a message before sending
 * Now includes XSS protection via sanitization
 */
export function validateMessage(
  text: string | null,
  maxLength: number = DEFAULT_SETTINGS.maxMessageLength
): MessageValidation {
  if (!text || text.trim().length === 0) {
    return { valid: false, error: 'Message cannot be empty' }
  }

  // Sanitize the message to prevent XSS attacks
  const sanitizedText = sanitizeMessage(text)

  if (sanitizedText.length === 0) {
    return { valid: false, error: 'Message contains invalid content' }
  }

  if (sanitizedText.length > maxLength) {
    return { 
      valid: false, 
      error: `Message exceeds maximum length of ${maxLength} characters` 
    }
  }

  // Check for spam patterns using centralized spam detection
  if (containsSpamPatterns(sanitizedText)) {
    return { valid: false, error: 'Message contains blocked content' }
  }

  // Additional check for rapid-fire messages (client-side only)
  // The spam patterns check handles repeated characters

  return { valid: true, sanitizedText }
}

/**
 * Format time for display
 */
export function formatChatTime(time: string): string {
  const [hours, minutes] = time.split(':')
  const hour = parseInt(hours)
  const ampm = hour >= 12 ? 'PM' : 'AM'
  const displayHour = hour % 12 || 12
  return `${displayHour}:${minutes} ${ampm}`
}

/**
 * Get remaining time until chat opens/closes
 */
export function getTimeUntilChatChange(startTime: string, endTime: string): string {
  const now = new Date()
  const currentTime = now.toTimeString().slice(0, 5)
  
  if (currentTime < startTime) {
    // Chat hasn't started yet
    const [startHour, startMin] = startTime.split(':').map(Number)
    const target = new Date()
    target.setHours(startHour, startMin, 0)
    const diff = target.getTime() - now.getTime()
    const hours = Math.floor(diff / (1000 * 60 * 60))
    const minutes = Math.floor((diff % (1000 * 60 * 60)) / (1000 * 60))
    return `Chat opens in ${hours}h ${minutes}m`
  } else if (currentTime > endTime) {
    // Chat closed for today
    return 'Chat closed for today'
  } else {
    // Chat is open
    const [endHour, endMin] = endTime.split(':').map(Number)
    const target = new Date()
    target.setHours(endHour, endMin, 0)
    const diff = target.getTime() - now.getTime()
    const hours = Math.floor(diff / (1000 * 60 * 60))
    const minutes = Math.floor((diff % (1000 * 60 * 60)) / (1000 * 60))
    return `Chat closes in ${hours}h ${minutes}m`
  }
}

/**
 * Check if user can delete a message (only their own, and only within time limit)
 */
export function canDeleteMessage(
  messageCreatedAt: string,
  messageSenderId: string,
  currentUserId: string,
  deletionWindowMinutes: number = 0 // 0 means deletion is disabled
): boolean {
  // Deletion is disabled by default for audit purposes
  if (deletionWindowMinutes === 0) return false
  
  if (messageSenderId !== currentUserId) return false
  
  const created = new Date(messageCreatedAt)
  const now = new Date()
  const diffMinutes = (now.getTime() - created.getTime()) / (1000 * 60)
  
  return diffMinutes <= deletionWindowMinutes
}

/**
 * Get chat status message
 */
export function getChatStatusMessage(restrictions: ChatRestrictions): string {
  if (!restrictions.isGloballyEnabled) {
    return '🔴 Chat Disabled'
  }
  
  if (!restrictions.currentTimeAllowed) {
    return `🕐 Available ${formatChatTime(restrictions.chatStartTime)} - ${formatChatTime(restrictions.chatEndTime)}`
  }
  
  if (!restrictions.canSendMessage && restrictions.reason) {
    return `⚠️ ${restrictions.reason}`
  }
  
  return '🟢 Chat Active'
}
