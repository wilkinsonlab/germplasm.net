module MapLayers
  # A distribution this server cannot read (yet): a format, a kind of shape
  # or a coordinate system it does not handle. The caller tries the layer's
  # next distribution, and the answer says why this one was not used.
  class Unsupported < StandardError; end
end
