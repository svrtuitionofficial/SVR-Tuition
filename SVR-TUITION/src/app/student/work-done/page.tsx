import { WorkDoneViewerWorkspace } from '@/components/work-done/WorkDoneViewerWorkspace'

export const metadata = {
  title: 'Work Done Log | SVR Tuition Student',
  description: 'View shared daily subjects, topics, and portions completed.',
}

export default function StudentWorkDonePage() {
  return <WorkDoneViewerWorkspace role="student" />
}
