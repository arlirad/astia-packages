#include <dbus/dbus.h>

#include <stdio.h>
#include <stdlib.h>

int main(void) {
    DBusError error;
    dbus_error_init(&error);

    const char* address = getenv("DBUS_SYSTEM_BUS_ADDRESS");
    if (address == NULL) address = "unix:path=/run/dbus/system_bus_socket";

    DBusConnection* connection = dbus_connection_open_private(address, &error);
    if (connection == NULL) {
        printf("dbus-client: open failed: %s\n", error.message);
        return 1;
    }

    if (!dbus_bus_register(connection, &error)) {
        printf("dbus-client: register failed: %s\n", error.message);
        return 1;
    }

    DBusMessage* call = dbus_message_new_method_call(
        "org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus", "ListNames");
    DBusMessage* reply = dbus_connection_send_with_reply_and_block(connection, call, 2000, &error);
    if (reply == NULL) {
        printf("dbus-client: call failed: %s\n", error.message);
        return 1;
    }

    DBusMessageIter iterator;
    dbus_message_iter_init(reply, &iterator);

    printf("dbus-client: names");

    if (dbus_message_iter_get_arg_type(&iterator) == DBUS_TYPE_ARRAY) {
        DBusMessageIter array;
        dbus_message_iter_recurse(&iterator, &array);

        while (dbus_message_iter_get_arg_type(&array) == DBUS_TYPE_STRING) {
            const char* name = NULL;

            dbus_message_iter_get_basic(&array, &name);
            printf(" %s", name);
            dbus_message_iter_next(&array);
        }
    }

    printf("\n");

    dbus_message_unref(reply);
    dbus_message_unref(call);
    dbus_connection_close(connection);

    return 0;
}
