# Puts fastlane/store into App Store Connect: every language, in order.
# Pictures that are already there stay, and others in the same place are
# replaced, so a run that failed can simply be started again.
#
#   /usr/bin/ruby scripts/store-pictures/upload.rb 1.0 [ios] [osx]
#
# Needs ASC_KEY_ID, ASC_ISSUER_ID and ASC_KEY_FILE. fastlane's own upload
# doesn't know the newest iPad's size and can leave the order mixed up.
gem 'fastlane'
require 'spaceship'
require 'net/http'
require 'json'
require 'digest'

TYPES = { 'phone' => 'APP_IPHONE_67', 'pad' => 'APP_IPAD_PRO_3GEN_129', 'mac' => 'APP_DESKTOP' }.freeze
TOKEN = Spaceship::ConnectAPI::Token.create(
  key_id: ENV.fetch('ASC_KEY_ID'), issuer_id: ENV.fetch('ASC_ISSUER_ID'),
  filepath: File.expand_path(ENV.fetch('ASC_KEY_FILE'))
)
LOCK = Mutex.new

def send_request(uri, verb, headers, body)
  request = Net::HTTP.const_get(verb.capitalize).new(uri, headers)
  request.body = body
  Net::HTTP.start(uri.host, uri.port, use_ssl: true, open_timeout: 20, read_timeout: 60) { |http| http.request(request) }
end

# Apple answers 5xx now and then: those are tried again, a refusal isn't.
def api(verb, path, body = nil)
  tries = 0
  begin
    token = LOCK.synchronize { TOKEN.refresh! if TOKEN.expired?; TOKEN.text }
    answer = send_request(URI("https://api.appstoreconnect.apple.com#{path}"), verb,
                          { 'Authorization' => "Bearer #{token}", 'Content-Type' => 'application/json' }, body && JSON.dump(body))
    raise IOError, "HTTP #{answer.code}" if answer.code.to_i >= 500 || answer.code == '429'
  rescue IOError, SystemCallError, Net::OpenTimeout, Net::ReadTimeout, OpenSSL::SSL::SSLError
    raise if (tries += 1) > 4
    sleep(2**tries)
    retry
  end
  raise "#{verb} #{path}: #{answer.body}" unless answer.code.start_with?('2')
  answer.body.to_s.empty? ? {} : JSON.parse(answer.body)
end

def upload(set, file)
  bytes = File.binread(file)
  made = api('POST', '/v1/appScreenshots', data: {
    type: 'appScreenshots', attributes: { fileName: File.basename(file), fileSize: bytes.bytesize },
    relationships: { appScreenshotSet: { data: { type: 'appScreenshotSets', id: set } } }
  })['data']
  made['attributes']['uploadOperations'].each do |part|
    headers = part['requestHeaders'].map { |h| [h['name'], h['value']] }.to_h
    answer = send_request(URI(part['url']), part['method'], headers, bytes.byteslice(part['offset'], part['length']))
    raise "#{file}: upload failed with HTTP #{answer.code}" unless answer.code.start_with?('2')
  end
  api('PATCH', "/v1/appScreenshots/#{made['id']}", data: {
    type: 'appScreenshots', id: made['id'], attributes: { uploaded: true, sourceFileChecksum: Digest::MD5.hexdigest(bytes) }
  })
  made['id']
end

def fill(localization, type, files)
  sets = api('GET', "/v1/appStoreVersionLocalizations/#{localization}/appScreenshotSets")['data']
  set = sets.find { |s| s['attributes']['screenshotDisplayType'] == type }
  set ||= api('POST', '/v1/appScreenshotSets', data: {
    type: 'appScreenshotSets', attributes: { screenshotDisplayType: type },
    relationships: { appStoreVersionLocalization: { data: { type: 'appStoreVersionLocalizations', id: localization } } }
  })['data']
  there = api('GET', "/v1/appScreenshotSets/#{set['id']}/appScreenshots")['data']
  kept = {}
  there.each do |shot|
    file = files.find { |f| Digest::MD5.file(f).hexdigest == shot['attributes']['sourceFileChecksum'] }
    if file && !kept[file] && (shot['attributes']['assetDeliveryState'] || {})['state'] == 'COMPLETE'
      kept[file] = shot['id']
    else
      api('DELETE', "/v1/appScreenshots/#{shot['id']}")
    end
  end
  order = files.map { |f| kept[f] || upload(set['id'], f) }
  api('PATCH', "/v1/appScreenshotSets/#{set['id']}/relationships/appScreenshots", data: order.map { |id| { type: 'appScreenshots', id: id } })
end

root = File.expand_path('../../fastlane/store', __dir__)
version = ARGV.shift or abort('Which version?')
app = api('GET', '/v1/apps?filter[bundleId]=com.qstrnd.FileTransfer')['data'].find { |a| a['attributes']['bundleId'] == 'com.qstrnd.FileTransfer' }
jobs = Queue.new
(ARGV.empty? ? %w[ios osx] : ARGV).each do |store|
  platform = { 'ios' => 'IOS', 'osx' => 'MAC_OS' }.fetch(store)
  found = api('GET', "/v1/apps/#{app['id']}/appStoreVersions?filter[platform]=#{platform}&filter[versionString]=#{version}")['data'].first or abort("No #{store} version #{version}")
  api('GET', "/v1/appStoreVersions/#{found['id']}/appStoreVersionLocalizations?limit=50")['data'].each do |localization|
    language = localization['attributes']['locale']
    Dir["#{root}/#{store}/#{language}/*.png"].sort.group_by { |f| File.basename(f)[/^[a-z]+/] }.each do |kind, files|
      jobs << [localization['id'], TYPES.fetch(kind), files, "#{store} #{language} #{kind}"]
    end
  end
end
failed = []
4.times.map do
  Thread.new do
    until jobs.empty?
      localization, type, files, name = (jobs.pop(true) rescue break)
      begin
        fill(localization, type, files)
        puts "#{name}: #{files.count}"
      rescue StandardError => e
        failed << name
        puts "#{name} FAILED: #{e.message[0, 300]}"
      end
    end
  end
end.each(&:join)
exit(failed.empty? ? 0 : 1)
