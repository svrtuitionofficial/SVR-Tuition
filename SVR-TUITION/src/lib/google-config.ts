// Defaults requested by SVR Tuition deployment.
// Environment variables still take priority when present.

export const DEFAULT_GOOGLE_SHEETS_SPREADSHEET_ID = '1_RCGOfbmk8AAw_Zgr5N12fvEQWQbLGM-1NqOg4JlVZY'
export const DEFAULT_GOOGLE_DRIVE_ROOT_FOLDER_ID = '1GFTHUjBpVD1Kua-ReIf6yhDmX0n5MtSl'
export const DEFAULT_HOMEWORK_DOCUMENTS_FOLDER_ID = '194Q8O2xBUu9zwcv1FBa6-Bpdq1xSgpCN'
export const DEFAULT_HOMEWORK_SUBMISSIONS_FOLDER_ID = '1_K0D5eLenE8T78TSm3kNIqGLC3hR1Tk1'

// Shared folder for student answer sheet submissions
// This is a publicly shared Drive folder where all answer scripts are stored
export const DEFAULT_ANSWER_SUBMISSIONS_FOLDER_ID = '1mTS-72r5f84SAvXxrZLSuWzAipo8YqmS'
export const DEFAULT_TEST_PAPERS_FOLDER_ID = '1jnxDh2ovHhEeUCClSO7Kl-JSns9BIiZi'

// Dedicated folders for Chat Attachments and Avatars
export const DEFAULT_CHAT_ATTACHMENTS_FOLDER_ID = '1fyLQGRC1GDKNAaiIsdUBSSyImlr8hpbk'
export const DEFAULT_AVATARS_FOLDER_ID = '1BnodhoLir_ApMFN4Um5pMgmaHHzlI-3U'
export const DEFAULT_QUESTION_PAPERS_FOLDER_ID = '121nyXd4VHJ_0sYRgaPHo12LAuPs6EMf1'

export function getConfiguredSpreadsheetId(): string {
  return process.env.GOOGLE_SHEETS_SPREADSHEET_ID || DEFAULT_GOOGLE_SHEETS_SPREADSHEET_ID
}

export function getConfiguredDriveRootFolderId(): string {
  return process.env.GOOGLE_DRIVE_ROOT_FOLDER_ID || DEFAULT_GOOGLE_DRIVE_ROOT_FOLDER_ID
}

export function getHomeworkDocumentsFolderId(): string {
  return process.env.GOOGLE_DRIVE_HOMEWORK_FOLDER_ID || DEFAULT_HOMEWORK_DOCUMENTS_FOLDER_ID
}

export function getHomeworkSubmissionsFolderId(): string {
  return process.env.GOOGLE_DRIVE_HOMEWORK_SUBMISSIONS_FOLDER_ID || DEFAULT_HOMEWORK_SUBMISSIONS_FOLDER_ID
}

export function getAnswerSubmissionsFolderId(): string {
  return process.env.GOOGLE_DRIVE_ANSWER_SUBMISSIONS_FOLDER_ID || DEFAULT_ANSWER_SUBMISSIONS_FOLDER_ID
}

export function getQuestionPapersFolderId(): string {
  return process.env.GOOGLE_DRIVE_QUESTION_PAPERS_FOLDER_ID || DEFAULT_QUESTION_PAPERS_FOLDER_ID
}

export function getChatAttachmentsFolderId(): string {
  return (
    process.env.GOOGLE_DRIVE_CHAT_FOLDER_ID ||
    process.env.GOOGLE_DRIVE_CHAT_ATTACHMENTS_FOLDER_ID ||
    DEFAULT_CHAT_ATTACHMENTS_FOLDER_ID
  )
}

export function getAvatarsFolderId(): string {
  return process.env.GOOGLE_DRIVE_AVATARS_FOLDER_ID || DEFAULT_AVATARS_FOLDER_ID
}

export function getTestPapersFolderId(): string {
  return process.env.GOOGLE_DRIVE_TEST_PAPERS_FOLDER_ID || DEFAULT_TEST_PAPERS_FOLDER_ID
}

