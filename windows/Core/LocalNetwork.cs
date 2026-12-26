using System.Net;
using System.Net.NetworkInformation;
using System.Net.Sockets;

namespace PhoneDeck;

public static class LocalNetwork
{
    public static bool IsPrivate(IPAddress a)
    {
        if (a.AddressFamily != AddressFamily.InterNetwork) return false;
        var b = a.GetAddressBytes();
        return b[0] is 10 or 127 || (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254) || (b[0] == 172 && b[1] is >= 16 and <= 31);
    }

    /// <summary>The address of the network that leads to the router. Virtual adapters usually have no gateway.</summary>
    public static string? Address() =>
        (from n in NetworkInterface.GetAllNetworkInterfaces()
         where n.OperationalStatus == OperationalStatus.Up && n.NetworkInterfaceType != NetworkInterfaceType.Loopback
         let p = n.GetIPProperties()
         from u in p.UnicastAddresses
         let b = u.Address.GetAddressBytes()
         where IsPrivate(u.Address) && !IPAddress.IsLoopback(u.Address) && !(b[0] == 169 && b[1] == 254)
         let routed = p.GatewayAddresses.Any(g => g.Address.AddressFamily == AddressFamily.InterNetwork && !g.Address.Equals(IPAddress.Any))
         orderby routed descending, n.NetworkInterfaceType == NetworkInterfaceType.Wireless80211 descending
         select u.Address.ToString()).FirstOrDefault();
}
