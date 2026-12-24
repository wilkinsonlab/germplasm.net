require 'zip'
require 'zlib'

module MapLayers
  # Members of a publisher's zip file, read with the rubyzip gem.
  #
  # Two small things are ours. We find a member by the end of its path, because
  # publishers move files between folders inside their zips. We also check each
  # member's CRC-32 while copying it, because rubyzip leaves that to the caller,
  # and a damaged map would otherwise give wrong answers without any error.
  module Unzip
    CHUNK = 1 << 20

    module_function

    # @return [Array<String>] the names of the file members (folders left out)
    # @raise [ArgumentError] if the file is not a zip
    def names(path)
      open_zip(path) { |zip| zip.entries.select(&:file?).map(&:name) }
    end

    # The member called +name+, or whose path ends in "/name"; case ignored.
    # @return [String, nil]
    def find(names, name)
      wanted = name.downcase
      names.find { |n| n.downcase == wanted } || names.find { |n| n.downcase.end_with?("/#{wanted}") }
    end

    # Copies member +name+ of the zip at +path+ to the file +to+.
    # @return [String] +to+
    # @raise [ArgumentError] if the member is damaged
    def extract(path, name, to)
      open_zip(path) do |zip|
        entry = zip.get_entry(name)
        crc = File.open(to, 'wb') { |out| copy(entry, out) }
        check(crc, entry, to)
      end
      to
    end

    # Writes the member to +out+ and returns the CRC-32 of what was written.
    def copy(entry, out)
      crc = Zlib.crc32
      entry.get_input_stream do |input|
        while (chunk = input.read(CHUNK))
          crc = Zlib.crc32(chunk, crc)
          out.write(chunk)
        end
      end
      crc
    rescue Zlib::Error => e
      raise ArgumentError, "#{entry.name} is damaged (#{e.message})"
    end

    def check(crc, entry, to)
      return if crc == entry.crc

      File.delete(to)
      raise ArgumentError, "#{entry.name} is damaged (checksum mismatch)"
    end

    def open_zip(path, &)
      Zip::File.open(path, &)
    rescue Zip::Error => e
      raise ArgumentError, "#{File.basename(path)} is not a zip file that can be read (#{e.message})"
    end
  end
end
