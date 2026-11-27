/**
 * Canary - A free and open-source MMORPG server emulator
 * Copyright (©) 2019–present OpenTibiaBR <opentibiabr@outlook.com>
 * Repository: https://github.com/opentibiabr/canary
 * License: https://github.com/opentibiabr/canary/blob/main/LICENSE
 * Contributors: https://github.com/opentibiabr/canary/graphs/contributors
 * Website: https://docs.opentibiabr.com/
 */

#include "server/server.hpp"

#include "server/network/message/outputmessage.hpp"
#include "config/configmanager.hpp"
#include "game/scheduling/dispatcher.hpp"
#include "creatures/players/management/ban.hpp"
#include "lib/di/container.hpp"

ServiceManager::~ServiceManager() {
	try {
		stop();
	} catch (std::exception &exception) {
		g_logger().error("{} - Catch exception error: {}", __FUNCTION__, exception.what());
	}
}

void ServiceManager::die() {
	io_service.stop();
}

void ServiceManager::run() {
	if (running) {
		g_logger().error("ServiceManager is already running!", __FUNCTION__);
		return;
	}

	assert(!running);
	running = true;
	io_service.run();
}

void ServiceManager::stop() {
	if (!running) {
		return;
	}

	running = false;

	for (auto &servicePortIt : acceptors) {
		try {
			io_service.post([servicePort = servicePortIt.second] { servicePort->onStopServer(); });
		} catch (const std::system_error &e) {
			g_logger().warn("[ServiceManager::stop] - Network error: {}", e.what());
		}
	}

	acceptors.clear();

	death_timer.expires_from_now(std::chrono::seconds(3));
	death_timer.async_wait([this](const std::error_code &err) {
		die();
	});
}

ServicePort::~ServicePort() {
	close();
}

bool ServicePort::is_single_socket() const {
	return !services.empty() && services.front()->is_single_socket();
}

std::string ServicePort::get_protocol_names() const {
	if (services.empty()) {
		return {};
	}

	std::string str = services.front()->get_protocol_name();
	for (size_t i = 1; i < services.size(); ++i) {
		str.push_back(',');
		str.push_back(' ');
		str.append(services[i]->get_protocol_name());
	}
	return str;
}

void ServicePort::accept() {
	if (!acceptor) {
		return;
	}

	auto connection = ConnectionManager::getInstance().createConnection(io_service, shared_from_this());
	acceptor->async_accept(connection->getSocket(), [self = shared_from_this(), connection](const std::error_code &error) { self->onAccept(connection, error); });
}

namespace {
	// Gerivia: o cliente web chega pelo websockify, então todos os jogadores da web aparecem com o
	// mesmo IP. O bloqueio de rajada de conexões (Ban::acceptConnection: 6 conexões seguidas em
	// menos de 0,5 s = 3 s bloqueado) derrubava logins e travava a reconexão em massa depois de um
	// reinício. IPs/redes em geriviaConnectionBurstExemptIps (ex.: "127.0.0.1,172.16.0.0/12")
	// pulam esse bloqueio; o limite por IP real fica no nginx, na frente do websockify.
	struct ExemptNet {
		uint32_t base;
		uint32_t mask;
	};

	uint32_t ipToHostOrder(uint32_t ip) {
		return ((ip & 0xFF) << 24) | (((ip >> 8) & 0xFF) << 16) | (((ip >> 16) & 0xFF) << 8) | ((ip >> 24) & 0xFF);
	}

	std::optional<ExemptNet> parseExemptNet(std::string item) {
		item.erase(0, item.find_first_not_of(" \t"));
		item.erase(item.find_last_not_of(" \t") + 1);
		if (item.empty()) {
			return std::nullopt;
		}
		uint32_t bits = 32;
		const auto slash = item.find('/');
		if (slash != std::string::npos) {
			try {
				bits = static_cast<uint32_t>(std::stoul(item.substr(slash + 1)));
			} catch (...) {
				return std::nullopt;
			}
			item = item.substr(0, slash);
			if (bits > 32) {
				return std::nullopt;
			}
		}
		uint32_t value = 0;
		int parts = 0;
		size_t start = 0;
		while (parts < 4) {
			const auto dot = item.find('.', start);
			const auto piece = item.substr(start, dot == std::string::npos ? std::string::npos : dot - start);
			try {
				const auto octet = std::stoul(piece);
				if (octet > 255) {
					return std::nullopt;
				}
				value = (value << 8) | static_cast<uint32_t>(octet);
			} catch (...) {
				return std::nullopt;
			}
			++parts;
			if (dot == std::string::npos) {
				break;
			}
			start = dot + 1;
		}
		if (parts != 4) {
			return std::nullopt;
		}
		const uint32_t mask = bits == 0 ? 0 : (0xFFFFFFFFu << (32 - bits));
		return ExemptNet { value & mask, mask };
	}

	bool isBurstExempt(uint32_t remoteIp) {
		static std::mutex cacheMutex;
		static std::string cachedConfig;
		static std::vector<ExemptNet> nets;
		const std::string config = g_configManager().getString(GERIVIA_CONNECTION_BURST_EXEMPT);
		if (config.empty()) {
			return false;
		}
		std::scoped_lock lock(cacheMutex);
		if (config != cachedConfig) {
			cachedConfig = config;
			nets.clear();
			size_t start = 0;
			while (start <= config.size()) {
				const auto comma = config.find(',', start);
				if (auto net = parseExemptNet(config.substr(start, comma == std::string::npos ? std::string::npos : comma - start))) {
					nets.push_back(*net);
				}
				if (comma == std::string::npos) {
					break;
				}
				start = comma + 1;
			}
		}
		const uint32_t ip = ipToHostOrder(remoteIp);
		return std::ranges::any_of(nets, [ip](const ExemptNet &net) { return (ip & net.mask) == net.base; });
	}
}

void ServicePort::onAccept(const Connection_ptr &connection, const std::error_code &error) {
	if (!error) {
		if (services.empty()) {
			return;
		}

		const auto remote_ip = connection->getIP();
		if (remote_ip != 0 && (isBurstExempt(remote_ip) || inject<Ban>().acceptConnection(remote_ip))) {
			const Service_ptr service = services.front();
			if (service->is_single_socket()) {
				connection->accept(service->make_protocol(connection));
			} else {
				connection->acceptInternal();
			}
		} else {
			connection->close(FORCE_CLOSE);
		}

		accept();
	} else if (error != asio::error::operation_aborted) {
		if (!pendingStart) {
			close();
			pendingStart = true;
			g_dispatcher().scheduleEvent(
				15000, [self = shared_from_this(), serverPort = serverPort] { ServicePort::openAcceptor(std::weak_ptr<ServicePort>(self), serverPort); }, "ServicePort::openAcceptor", DispatcherLane::Maintenance
			);
		}
	}
}

Protocol_ptr ServicePort::make_protocol(bool checksummed, NetworkMessage &msg, const Connection_ptr &connection) const {
	const uint8_t protocolID = msg.getByte();
	for (auto &service : services) {
		if (protocolID != service->get_protocol_identifier()) {
			continue;
		}

		if ((checksummed && service->is_checksummed()) || !service->is_checksummed()) {
			return service->make_protocol(connection);
		}
	}
	return nullptr;
}

void ServicePort::onStopServer() const {
	close();
}

void ServicePort::openAcceptor(const std::weak_ptr<ServicePort> &weak_service, uint16_t port) {
	if (const auto service = weak_service.lock()) {
		service->open(port);
	}
}

void ServicePort::open(uint16_t port) {
	close();

	serverPort = port;
	pendingStart = false;

	try {
		if (g_configManager().getBoolean(BIND_ONLY_GLOBAL_ADDRESS)) {
			acceptor = std::make_unique<asio::ip::tcp::acceptor>(io_service, asio::ip::tcp::endpoint(asio::ip::address(asio::ip::address_v4::from_string(g_configManager().getString(IP))), serverPort));
		} else {
			acceptor = std::make_unique<asio::ip::tcp::acceptor>(io_service, asio::ip::tcp::endpoint(asio::ip::address(asio::ip::address_v4(INADDR_ANY)), serverPort));
		}

		acceptor->set_option(asio::ip::tcp::no_delay(true));

		accept();
	} catch (const std::system_error &e) {
		g_logger().warn("[ServicePort::open] - Error code: {}", e.what());

		pendingStart = true;
		g_dispatcher().scheduleEvent(
			15000,
			[self = shared_from_this(), port] { ServicePort::openAcceptor(std::weak_ptr<ServicePort>(self), port); }, "ServicePort::openAcceptor", DispatcherLane::Maintenance
		);
	}
}

void ServicePort::close() const {
	if (acceptor && acceptor->is_open()) {
		std::error_code error;
		acceptor->close(error);
	}
}

bool ServicePort::add_service(const Service_ptr &new_svc) {
	if (std::ranges::any_of(services, [](const Service_ptr &svc) { return svc->is_single_socket(); })) {
		return false;
	}

	services.emplace_back(new_svc);
	return true;
}
