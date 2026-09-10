import React from 'react'
import { Segmented, Select } from '../../../components/ui'
import type { Profile } from '../../../types/database'

type Props = {
  students: Profile[]
  value: string | null
  onChange: (id: string) => void
  /** When set, prepends an "all children" option with this label (value `'all'`). */
  allLabel?: string
}

const nameOf = (s: Profile) => s.full_name || s.email

/** Web: native <select> of full_name shown only when more than one linked student. */
export function StudentSelector({ students, value, onChange, allLabel }: Props) {
  if (students.length <= 1) return null
  const options = [...(allLabel ? [{ value: 'all', label: allLabel }] : []), ...students.map((s) => ({ value: s.id, label: nameOf(s) }))]
  if (options.length <= 3) return <Segmented value={value ?? options[0].value} options={options} onChange={onChange} />
  return <Select label="Select student" value={value} options={options} onChange={onChange} searchable={options.length > 8} />
}
