import React from 'react'
import type { AdminTabProps } from '../../navigation/types'
import { UserManager } from './components/UserManager'

export default function TutorsScreen(_props: AdminTabProps<'AdminTutors'>) {
  return <UserManager role="tutor" />
}
