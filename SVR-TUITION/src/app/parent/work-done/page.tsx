import { WorkDoneViewerWorkspace } from '@/components/work-done/WorkDoneViewerWorkspace'

export const metadata = {
  title: 'Work Done Log | SVR Tuition Parent',
  description: 'View shared daily subjects, topics, and portions completed for your child.',
}

export default function ParentWorkDonePage() {
  return <WorkDoneViewerWorkspace role="parent" />
}
