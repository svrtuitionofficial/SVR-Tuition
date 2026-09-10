import React from 'react'
import type { AdminTabProps } from '../../navigation/types'
import { UserManager } from './components/UserManager'

export default function StudentsScreen(_props: AdminTabProps<'AdminStudents'>) {
  return <UserManager role="student" />
}
