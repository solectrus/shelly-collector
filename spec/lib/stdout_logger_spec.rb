require 'stdout_logger'

describe StdoutLogger do
  let(:logger) { described_class.new }

  let(:message) { 'This is the message' }

  describe '#info' do
    subject(:info) { logger.info(message) }

    it { expect { info }.to output("#{message}\n").to_stdout }

    context 'without newline' do
      subject(:info) { logger.info(message, newline: false) }

      it { expect { info }.to output(message).to_stdout }
    end
  end

  describe '#success' do
    subject(:success) { logger.success(message) }

    it { expect { success }.to output(/#{message}/).to_stdout }
    it { expect { success }.to output(/\e\[32m/).to_stdout }
  end

  describe '#warn' do
    subject(:warn) { logger.warn(message) }

    it { expect { warn }.to output(/#{message}/).to_stdout }
    it { expect { warn }.to output(/\e\[33m/).to_stdout }
  end

  describe '#error' do
    subject(:error) { logger.error(message) }

    it { expect { error }.to output(/#{message}/).to_stdout }
    it { expect { error }.to output(/\e\[31m/).to_stdout }
  end
end
