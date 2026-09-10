import React from 'react'
import { View } from 'react-native'
import { spacing } from '../../theme'
import { DateField, Input } from '../ui'
import type { StudentDetails } from '../../auth/AuthProvider'

export const EMPTY_DETAILS: StudentDetails = { fullName: '', phone: '', fatherName: '', fatherPhone: '', motherName: '', motherPhone: '', address: '', dateOfBirth: '' }

type Props = {
  value: StudentDetails
  onChange: (next: StudentDetails) => void
  disabled?: boolean
  addressLabel?: string
}

/** Signup / complete-profile detail fields (everything except full name, email, password). Copy mirrors the web forms. */
export function StudentDetailsFields({ value, onChange, disabled, addressLabel = 'Address' }: Props) {
  const set = (k: keyof StudentDetails) => (v: string) => onChange({ ...value, [k]: v })
  const phoneProps = { keyboardType: 'phone-pad' as const, autoComplete: 'tel' as const, textContentType: 'telephoneNumber' as const, placeholder: '9876543210', editable: !disabled, required: true }
  const nameProps = { autoCapitalize: 'words' as const, editable: !disabled, required: true }
  return (
    <>
      <Input label="Mobile Number" value={value.phone} onChangeText={set('phone')} {...phoneProps} />
      <View style={{ flexDirection: 'row', gap: spacing.md }}>
        <Input label="Father Name" value={value.fatherName} onChangeText={set('fatherName')} placeholder="Father's full name" containerStyle={{ flex: 1 }} {...nameProps} />
        <Input label="Father Mobile Number" value={value.fatherPhone} onChangeText={set('fatherPhone')} containerStyle={{ flex: 1 }} {...phoneProps} />
      </View>
      <View style={{ flexDirection: 'row', gap: spacing.md }}>
        <Input label="Mother Name" value={value.motherName} onChangeText={set('motherName')} placeholder="Mother's full name" containerStyle={{ flex: 1 }} {...nameProps} />
        <Input label="Mother Mobile Number" value={value.motherPhone} onChangeText={set('motherPhone')} containerStyle={{ flex: 1 }} {...phoneProps} />
      </View>
      <Input label={addressLabel} value={value.address} onChangeText={set('address')} placeholder="Enter full residential address" multiline numberOfLines={3} autoComplete="street-address" textContentType="fullStreetAddress" editable={!disabled} required />
      <DateField label="Date of Birth" value={value.dateOfBirth} onChange={set('dateOfBirth')} maximumDate={new Date()} disabled={disabled} required />
    </>
  )
}
