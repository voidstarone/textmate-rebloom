# What this prints is compared to smoke.expected, printed by the Intel build that the
# Bundle Support bundle downloads.

require 'digest/md5'
require 'digest/sha1'
require 'digest/sha2'
require 'zlib'
require 'stringio'
require 'strscan'
require 'yaml'
require 'iconv'
require 'nkf'
require 'socket'
require 'pty'
require 'etc'
require 'bigdecimal'
require 'io/wait'
require 'syslog'
require 'open3'
require 'erb'
require 'cgi'
require 'rexml/document'
require 'tempfile'
require 'set'
require 'time'
require 'timeout'
require 'fcntl'
require 'thread'
require 'sdbm'
require 'dl'
require 'racc/parser'
require 'optparse'
require 'shellwords'
require 'webrick'
require 'net/http'
require 'open-uri'
require 'csv'

def check (name)
  result = begin
    yield
  rescue Exception => e
    "EXC #{e.class}: #{e.message}"
  end
  puts "#{name}: #{result.inspect}"
end

check(:md5) { Digest::MD5.hexdigest('a'*1000) }
check(:sha2) { Digest::SHA256.hexdigest('x') }
check(:sha1) { Digest::SHA1.hexdigest('x') }
check(:zlib) { Zlib::Inflate.inflate(Zlib::Deflate.deflate('hello '*1000)).size }
check(:yaml) { YAML.load({'a'=>[1,2.5,nil,'ü'],:b=>{'c'=>true}}.to_yaml)['a'] }
check(:iconv) { Iconv.conv('UTF-16BE','UTF-8','é').unpack('H*') }
check(:pack) { [1,-2,3.5,2**40,'ab'].pack('nNdQa4').unpack('nNdQa4') }
check(:big) { (2**200).to_s + ' ' + (3**150 % 10**20).to_s }
check(:bigdec) { (BigDecimal('1')/3).to_s }
check(:float) { [1.0/3,Math.sqrt(2),1e300*1e10,-1.5.floor, "%.10f" % Math::PI] }
check(:open3) { Open3.popen3('cat; echo err >&2'){|i,o,e| i.write 'hi'; i.close; [o.read,e.read]} }
check(:bt) { `echo sub; exit 3`.chomp + $?.exitstatus.to_s }
check(:sock) { s=TCPServer.new('127.0.0.1',0);p=s.addr[1];t=Thread.new{c=s.accept;c.puts 'yo';c.close};r=TCPSocket.new('127.0.0.1',p).gets;t.join;r }
check(:threads) { q=Queue.new;ts=(1..20).map{|i|Thread.new{200.times{|j|q<<i*j;Thread.pass if j%7==0}}};ts.each{|t|t.join};s=0;s+=q.pop until q.empty?;s }
check(:cc) { r=[];c=nil;n=0;callcc{|k|c=k};n+=1;r<<n;c.call if n<4;r }
check(:gc) { a=[];30000.times{|i|a<<"s#{i}"*3;a.shift if a.size>500};GC.start;ObjectSpace.each_object(String){}.class;a.size }
check(:catch) { catch(:a){[1,2].each{|x|begin; throw :a,x; ensure; $z=9; end}}+$z }
check(:tmo) { begin;timeout(0.2){sleep 5};rescue Timeout::Error;:to;end }
check(:rexml) { REXML::Document.new('<a><b c="1">t</b></a>').elements['a/b'].text }
check(:erb) { ERB.new('<%= 1+1 %>x').result }
check(:time) { Time.at(0).utc.xmlschema }
check(:re) { "héllo wörld".scan(/\w+/u) }
check(:marsh) { Marshal.load(Marshal.dump([1,:a,2**70,1.5,{'x'=>nil}])) }
check(:sort) { (1..1000).sort_by{|x|-x}.first(3) }
check(:ioselect) { r,w=IO.pipe;w<<'q';IO.select([r],nil,nil,1)[0].size }
check(:fork) { r,w=IO.pipe;pid=fork{w<<'ch';w.close};w.close;Process.wait(pid);r.read }
check(:trap) { x=0;trap('USR1'){x=1};Process.kill('USR1',$$);sleep 0.05;x }
check(:csv) { CSV.parse_line('a,"b,c"').to_a }
check(:drb) { require 'drb';o=Object.new;def o.hi(x) x+1 end;DRb.start_service('druby://127.0.0.1:0',o);DRbObject.new_with_uri(DRb.uri).hi(4) }
