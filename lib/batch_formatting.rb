module BatchFormatting
  def format_values(record, widths)
    [
      Time.at(record.time).localtime.strftime('%H:%M:%S'),
      format_field('Power', record.power&.round(1), widths[:power], 'W'),
      format_field('Temperature', record.temp, widths[:temp], '°C'),
    ].compact.join(', ')
  end

  def format_field(label, value, width, unit)
    "#{label} #{value.to_s.rjust(width)} #{unit}" if value
  end

  def max_field_length(records)
    records.filter_map { |r| yield(r)&.length }.max
  end
end
