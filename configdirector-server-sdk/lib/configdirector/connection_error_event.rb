# frozen_string_literal: true

module ConfigDirector
  # What the +connection_error+ handlers receive when ConfigDirector rejects the connection. The client keeps
  # trying. Two events with the same error are equal.
  #
  # @!attribute [r] error
  #   @return [ConfigDirectorConnectionError] why the connection failed. Its +status+ is the HTTP status
  #     ConfigDirector answered with.
  ConnectionErrorEvent = Data.define(:error)
end
